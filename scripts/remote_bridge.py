#!/usr/bin/env python3
"""Serve explicitly configured workspace commands over HTTPS."""

import argparse
import hmac
import json
import os
from pathlib import Path
import selectors
import signal
import ssl
import subprocess
import time
from http.server import BaseHTTPRequestHandler, HTTPServer


MAX_OUTPUT = 128_000
MAX_SECONDS = 20


def execute(argv, workspace):
    process = subprocess.Popen(
        argv, cwd=workspace, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
        stderr=subprocess.PIPE, start_new_session=True,
        env={'PATH': '/usr/bin:/bin', 'LANG': 'C.UTF-8', 'HOME': str(workspace)},
    )
    output = {'stdout': bytearray(), 'stderr': bytearray()}
    deadline = time.monotonic() + MAX_SECONDS
    stopped = None
    try:
        with selectors.DefaultSelector() as selector:
            selector.register(process.stdout, selectors.EVENT_READ, 'stdout')
            selector.register(process.stderr, selectors.EVENT_READ, 'stderr')
            while selector.get_map():
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    stopped = 'Command timed out.'
                    break
                for key, _ in selector.select(remaining):
                    chunk = os.read(key.fd, 8192)
                    if not chunk:
                        selector.unregister(key.fileobj)
                        continue
                    space = MAX_OUTPUT - sum(map(len, output.values()))
                    output[key.data] += chunk[:space]
                    if len(chunk) > space:
                        stopped = 'Output limit reached.'
                        break
                if stopped:
                    break
        if not stopped:
            try:
                process.wait(timeout=max(0, deadline - time.monotonic()))
            except subprocess.TimeoutExpired:
                stopped = 'Command timed out.'
    finally:
        if process.poll() is None or stopped:
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except ProcessLookupError:
                pass
        process.wait()
        process.stdout.close()
        process.stderr.close()
    result = {key: value.decode('utf-8', errors='replace') for key, value in output.items()}
    if stopped:
        result['stderr'] += '\n' + stopped
    result['exitCode'] = 124 if stopped else process.returncode
    return result


class Handler(BaseHTTPRequestHandler):
    protocol_version = 'HTTP/1.0'

    def setup(self):
        self.request.settimeout(8)
        super().setup()

    def do_POST(self):
        if self.path != '/v1/run':
            self.send_error(404)
            return
        supplied = self.headers.get('Authorization', '').encode('latin-1', errors='replace')
        if not hmac.compare_digest(supplied, self.server.authorization):
            self.send_error(401)
            return
        try:
            length = int(self.headers.get('Content-Length', '0'))
            if not 0 < length <= 8192:
                raise ValueError
            args = json.loads(self.rfile.read(length))['argv']
            if not isinstance(args, list) or not args or not all(isinstance(arg, str) for arg in args):
                raise ValueError
        except (ValueError, KeyError, TypeError, TimeoutError):
            self.send_error(400)
            return
        command = self.server.actions.get(tuple(args))
        if command is None:
            self.send_error(403)
            return
        try:
            result = execute(command, self.server.workspace)
        except OSError:
            self.send_error(500)
            return
        body = json.dumps(result, ensure_ascii=False).encode('utf-8')
        self.send_response(200)
        self.send_header('Content-Type', 'application/json')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--bind', default='127.0.0.1')
    parser.add_argument('--port', type=int, default=8443)
    parser.add_argument('--workspace', type=Path, required=True)
    parser.add_argument('--actions', type=Path, required=True)
    parser.add_argument('--certificate', type=Path, required=True)
    parser.add_argument('--private-key', type=Path, required=True)
    parser.add_argument('--token-file', type=Path, required=True)
    settings = parser.parse_args()
    if settings.token_file.stat().st_mode & 0o077:
        parser.error('Token file must be readable only by its owner')
    token = settings.token_file.read_text().strip()
    if len(token) < 32 or not token.isascii() or not token.isalnum():
        parser.error('Use at least 32 alphanumeric characters for the token')
    workspace = settings.workspace.resolve(strict=True)
    if not workspace.is_dir():
        parser.error('Workspace must be a directory')
    allowed = {}
    for action in json.loads(settings.actions.read_text()):
        request, command = action['request'], action['command']
        if (not isinstance(request, list) or not request or not isinstance(command, list) or not command
                or not all(isinstance(value, str) for value in request + command)
                or not Path(command[0]).is_absolute()):
            parser.error('Each action needs a request argv and an absolute executable argv')
        key = tuple(request)
        if key in allowed:
            parser.error('Duplicate action')
        allowed[key] = command
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.minimum_version = ssl.TLSVersion.TLSv1_2
    tls.load_cert_chain(settings.certificate, settings.private_key)
    with HTTPServer((settings.bind, settings.port), Handler) as server:
        server.workspace = workspace
        server.actions = allowed
        server.authorization = b'Bearer ' + token.encode('ascii')
        server.socket = tls.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
        server.serve_forever()


if __name__ == '__main__':
    main()
