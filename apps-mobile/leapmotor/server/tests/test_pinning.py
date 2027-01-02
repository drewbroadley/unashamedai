"""The server must prove who it is before anything is sent to it."""

from datetime import datetime, timedelta, timezone
from http.server import BaseHTTPRequestHandler, HTTPServer
import ssl
from threading import Thread

from cryptography import x509
from cryptography.hazmat.primitives import hashes
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.serialization import Encoding, NoEncryption, PrivateFormat
from cryptography.x509.oid import NameOID
import pytest
import requests

from c10_server.pinning import pin_session, public_key_pin


def test_only_a_known_server_key_is_trusted(tmp_path) -> None:
    key = ec.generate_private_key(ec.SECP256R1())
    name, now = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "fake")]), datetime.now(timezone.utc)
    cert = (x509.CertificateBuilder().subject_name(name).issuer_name(name).public_key(key.public_key()).serial_number(1)
            .not_valid_before(now - timedelta(days=1)).not_valid_after(now + timedelta(days=1)).sign(key, hashes.SHA256()))
    pem = tmp_path / "s.pem"
    pem.write_bytes(cert.public_bytes(Encoding.PEM) + key.private_bytes(Encoding.PEM, PrivateFormat.PKCS8, NoEncryption()))
    received = []

    class Handler(BaseHTTPRequestHandler):
        def do_POST(self) -> None:
            received.append(self.path)
            self.send_response(200)
            self.end_headers()

        def log_message(self, *_args) -> None: ...

    server = HTTPServer(("127.0.0.1", 0), Handler)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.load_cert_chain(pem)
    server.socket = context.wrap_socket(server.socket, server_side=True)
    Thread(target=server.serve_forever, daemon=True).start()
    url = f"https://127.0.0.1:{server.server_port}"
    try:
        stranger = requests.Session()
        pin_session(stranger, url, ("not-this-key",))
        with pytest.raises(requests.exceptions.SSLError, match="isn't one we trust"):
            stranger.post(f"{url}/login", data="password", verify=False, timeout=5)
        assert received == []
        known = requests.Session()
        pin_session(known, url, (public_key_pin(cert.public_bytes(Encoding.DER)),))
        assert known.post(f"{url}/login", verify=False, timeout=5).status_code == 200
        assert received == ["/login"]
    finally:
        server.shutdown()
    with pytest.raises(ValueError):
        pin_session(requests.Session(), "http://example.com", ())
