"""One request to a Bitwarden native messaging host, as the browser extension makes it: Noise NN over P-256, AES-GCM,
CBOR frames in JSON envelopes. Written separately from the service's own library, so the two check each other.

  host.py <host command> <request type> <user id>      prints the result as JSON
"""

import hashlib
import hmac
import json
import struct
import subprocess
import sys

import cbor2
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.hazmat.primitives.ciphers.aead import AESGCM
from cryptography.hazmat.primitives.serialization import Encoding, PublicFormat

NAME = b"Noise_NN_P256_AESGCM_SHA256"


def hkdf(salt, ikm):
    prk = hmac.digest(salt, ikm, "sha256")
    one = hmac.digest(prk, b"\x01", "sha256")
    return one, hmac.digest(prk, one + b"\x02", "sha256")


def nonce(n):
    return b"\0" * 4 + struct.pack(">Q", n)


def main(command, kind, user):
    host = subprocess.Popen([command, "/x/com.8bit.bitwarden.json"], stdin=subprocess.PIPE, stdout=subprocess.PIPE)

    def recv():
        size = host.stdout.read(4)
        if len(size) < 4:
            sys.exit("the host closed the pipe")
        return json.loads(host.stdout.read(struct.unpack("=I", size)[0]))

    def send(frame, topic=None):
        data = json.dumps({"type": "bitwarden-ipc-message", "message": {
            "destination": "DesktopRenderer", "payload": list(cbor2.dumps(frame)), "topic": topic}}).encode()
        host.stdin.write(struct.pack("=I", len(data)) + data)
        host.stdin.flush()

    def recv_frame():
        return cbor2.loads(bytes(recv()["message"]["payload"]))

    assert recv() == {"command": "connected"}
    h = ck = NAME.ljust(32, b"\0")
    h = hashlib.sha256(h).digest()  # empty prologue
    mine = ec.generate_private_key(ec.SECP256R1())
    e = mine.public_key().public_bytes(Encoding.X962, PublicFormat.UncompressedPoint)
    h = hashlib.sha256(h + e).digest()
    h = hashlib.sha256(h).digest()  # empty payload
    send({"HandshakeStart": {"ciphersuite": NAME.decode(), "noise_frame": list(e)}})
    finish = bytes(recv_frame()["HandshakeFinish"])
    theirs, tag = finish[:65], finish[65:]
    h = hashlib.sha256(h + theirs).digest()
    ck, k = hkdf(ck, mine.exchange(ec.ECDH(), ec.EllipticCurvePublicKey.from_encoded_point(ec.SECP256R1(), theirs)))
    AESGCM(k).decrypt(nonce(0), tag, h)
    to_host, from_host = hkdf(ck, b"")

    body = json.dumps({"request": {"user_id": user} if kind != "AuthenticateBiometrics" else None, "request_id": "1",
                       "request_type": kind, "response_topic": "RpcResponseMessage:1"}).encode()
    send({"TransportFrame": {"payload": AESGCM(to_host).encrypt(nonce(1), body, b""), "nonce": 1}}, "RpcRequestMessage")
    reply = recv_frame()["TransportFrame"]
    print(json.dumps(json.loads(AESGCM(from_host).decrypt(nonce(reply["nonce"]), bytes(reply["payload"]), b""))["result"]))
    host.stdin.close()


if __name__ == "__main__":
    main(*sys.argv[1:])
