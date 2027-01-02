"""Checks that we're talking to Leapmotor before sending anything.

Leapmotor signs its server certificate with a private authority, so normal checks can't be
used and leapmotor-api turns them off. This compares the server's public key with a known one.
"""

from __future__ import annotations

import base64
import hashlib
import ssl

from cryptography import x509
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat
import requests
from requests.adapters import HTTPAdapter
from urllib3.connection import HTTPSConnection
from urllib3.connectionpool import HTTPSConnectionPool

# appgateway.leapmotor-international.de, certificate valid to 13 August 2027.
GATEWAY_PINS = ("gVb+SZ2GBCAhSDc1IA2Ra6jc+O4UrAEZWUmZG6FnQvU=",)


def public_key_pin(certificate_der: bytes) -> str:
    key = x509.load_der_x509_certificate(certificate_der).public_key()
    return base64.b64encode(hashlib.sha256(key.public_bytes(Encoding.DER, PublicFormat.SubjectPublicKeyInfo)).digest()).decode()


def pin_session(session: requests.Session, base_url: str, pins: tuple[str, ...]) -> None:
    """Make every request to base_url fail unless the server holds one of these keys."""
    if not base_url.lower().startswith("https://"):
        raise ValueError("The Leapmotor address must start with https://")

    class PinnedConnection(HTTPSConnection):
        def connect(self) -> None:
            super().connect()
            seen = public_key_pin(self.sock.getpeercert(binary_form=True))
            if seen not in pins:
                self.close()
                raise ssl.SSLError(f"The server's key isn't one we trust ({seen}). Nothing was sent.")

    class PinnedPool(HTTPSConnectionPool):
        ConnectionCls = PinnedConnection

    class PinnedAdapter(HTTPAdapter):
        def init_poolmanager(self, *args, **kwargs) -> None:
            super().init_poolmanager(*args, **kwargs)
            self.poolmanager.pool_classes_by_scheme = {"https": PinnedPool}

    session.trust_env = False  # a proxy from the environment would bypass the check
    session.mount("https://", PinnedAdapter())
