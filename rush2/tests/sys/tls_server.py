#!/usr/bin/env python3
"""tls_server.py FOLDER COMMAND ARG...   makes an authority and certificates of its own in the folder, starts servers on this machine and
runs COMMAND FOLDER PORT_GOOD PORT_OTHER_NAME PORT_OLD PORT_SILENT for each program that is given. Nothing leaves the machine, and the
authority is known to nobody: no store of the system is changed."""
import os
import socket
import ssl
import subprocess
import sys
import threading

folder = sys.argv[1]


def ssl_tool(*args):
    subprocess.run(["openssl", *args], check=True, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, cwd=folder)


def certificate(name, host, *when):
    ssl_tool("req", "-newkey", "rsa:2048", "-nodes", "-keyout", name + ".key", "-out", name + ".csr", "-subj", "/CN=" + host)
    open(os.path.join(folder, name + ".ext"), "w").write("subjectAltName=DNS:%s\nextendedKeyUsage=serverAuth\n" % host)
    ssl_tool("x509", "-req", "-in", name + ".csr", "-CA", "ca.pem", "-CAkey", "ca.key", "-CAcreateserial", "-out", name + ".pem", "-sha256", "-extfile", name + ".ext", *when)


def echo(raw, context):
    try:
        with context.wrap_socket(raw, server_side=True) as s:
            while True:
                b = s.recv(65536)
                if not b:
                    return
                s.sendall(b)
                if b.endswith(b"end\n"):
                    return
    except (ssl.SSLError, OSError):
        pass                                                      # the client has refused us or has gone


def serve(name):
    l = socket.create_server(("127.0.0.1", 0), backlog=256)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER) if name else None
    if name:
        context.load_cert_chain(os.path.join(folder, name + ".pem"), os.path.join(folder, name + ".key"))
    kept = []

    def loop():
        while True:
            s, _ = l.accept()
            if context is None:
                kept.append(s)
            else:
                threading.Thread(target=echo, args=(s, context), daemon=True).start()
    threading.Thread(target=loop, daemon=True).start()
    return str(l.getsockname()[1])


ssl_tool("req", "-x509", "-newkey", "rsa:2048", "-nodes", "-keyout", "ca.key", "-out", "ca.pem", "-days", "30", "-subj", "/CN=Rush test")
ssl_tool("x509", "-in", "ca.pem", "-outform", "DER", "-out", "ca.der")
certificate("good", "localhost", "-days", "30")
certificate("other", "example.org", "-days", "30")
certificate("old", "localhost", "-not_before", "20250101000000Z", "-not_after", "20250201000000Z")
ports = [serve("good"), serve("other"), serve("old"), serve(None)]
sys.exit(max(subprocess.run([c, folder] + ports, stdin=subprocess.DEVNULL).returncode & 255 for c in sys.argv[2:]))
