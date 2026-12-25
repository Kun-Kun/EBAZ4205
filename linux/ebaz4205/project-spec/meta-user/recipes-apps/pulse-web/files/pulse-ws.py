"""Serve WebSocket requests through the existing pulse register CGI."""

import argparse
import asyncio
import ipaddress
import json
import os
import signal
from contextlib import suppress
from http import HTTPStatus
from urllib.error import HTTPError
from urllib.request import ProxyHandler, Request, build_opener

from websockets.exceptions import ConnectionClosed
from websockets.legacy.server import serve


REGISTER_PATH = "/cgi-bin/registers"
WEB_ROOT = "/usr/share/pulse-web"
HTTP_PORT = 8080
WS_PORT = 8081


def error_response(status, message):
    return {"status": status, "body": {"error": message}}


def forward_registers(address, query, data):
    url = f"http://{address}:{HTTP_PORT}{REGISTER_PATH}"
    if query:
        url += f"?{query}"
    request = Request(url, data=data, headers={
        "Content-Type": "application/x-www-form-urlencoded",
        "X-Pulse-Request": "1",
    })
    try:
        try:
            response = build_opener(ProxyHandler({})).open(request, timeout=4)
        except HTTPError as error:
            response = error
        with response:
            return {"status": response.code, "body": json.load(response)}
    except (OSError, ValueError):
        return error_response(503, "Pulse registers are unavailable")


async def handle_message(address, message):
    try:
        if not isinstance(message, str):
            raise ValueError
        request = json.loads(message)
        query = request.get("query", "")
        if query not in ("", "output=l19", "output=l20"):
            return error_response(400, "Expected output=l19 or output=l20")
        body = request.get("body")
        data = None if body is None else body.encode("ascii")
        if data is not None and not 1 <= len(data) <= 99:
            return error_response(400, "Invalid request body length")
    except (AttributeError, ValueError):
        return error_response(400, "Expected a JSON object with a form body or null")
    return await asyncio.to_thread(forward_registers, address, query, data)


async def run(address):
    async def handle_client(websocket):
        with suppress(ConnectionClosed):
            async for message in websocket:
                response = await handle_message(address, message)
                await websocket.send(json.dumps(response))

    async def check_request(path, headers):
        if path != REGISTER_PATH:
            return HTTPStatus.NOT_FOUND, [], b"Use /cgi-bin/registers\n"
        hosts = headers.get_all("Host")
        if len(hosts) == 1:
            host = hosts[0]
            if host in (address, f"{address}:{WS_PORT}") or (
                address == "127.0.0.1" and host.split(":", 1)[0] in ("127.0.0.1", "localhost")
            ):
                if headers.get_all("X-Pulse-Request") == ["1"]:
                    return None
        return HTTPStatus.FORBIDDEN, [], b"Use the listen address and X-Pulse-Request: 1\n"

    stop = asyncio.Event()
    loop = asyncio.get_running_loop()
    loop.add_signal_handler(signal.SIGINT, stop.set)
    loop.add_signal_handler(signal.SIGTERM, stop.set)
    async with serve(
        handle_client, address, WS_PORT, process_request=check_request,
        origins=[None], compression=None, max_size=512, max_queue=4, close_timeout=1,
    ):
        httpd = await asyncio.create_subprocess_exec(
            "busybox", "httpd", "-f", "-p", f"{address}:{HTTP_PORT}", "-h", WEB_ROOT,
            env=dict(os.environ, PULSE_WEB_HOST=address),
        )
        httpd_exit = asyncio.create_task(httpd.wait())
        stopping = asyncio.create_task(stop.wait())
        try:
            done, _ = await asyncio.wait((httpd_exit, stopping), return_when=asyncio.FIRST_COMPLETED)
            if httpd_exit in done:
                return httpd_exit.result() or 1
        finally:
            stopping.cancel()
            if httpd.returncode is None:
                with suppress(ProcessLookupError):
                    httpd.terminate()
            await httpd_exit
    return 0


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description="Serve pulse generator HTTP and WebSocket controls")
    parser.add_argument("address", type=ipaddress.IPv4Address)
    args = parser.parse_args()
    if args.address.is_unspecified:
        parser.error("Specify a single IPv4 listen address")
    raise SystemExit(asyncio.run(run(str(args.address))))
