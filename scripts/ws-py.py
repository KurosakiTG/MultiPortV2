#!/usr/bin/env python3
"""Lightweight asyncio Python3 WebSocket-to-SSH bridge on port 8880."""

import asyncio
import base64
import hashlib
import os
import signal
import sys

LISTEN_HOST = os.environ.get("WS_PY_HOST", "0.0.0.0")
LISTEN_PORT = int(os.environ.get("WS_PY_PORT", "8880"))
TARGET_HOST = os.environ.get("WS_PY_TARGET_HOST", "127.0.0.1")
TARGET_PORT = int(os.environ.get("WS_PY_TARGET_PORT", "22"))
WS_GUID = "258EAFA5-E914-47DA-95CA-C5AB0DC85B11"


async def pipe(reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
    try:
        while True:
            data = await reader.read(65536)
            if not data:
                break
            writer.write(data)
            await writer.drain()
    except (OSError, asyncio.CancelledError):
        pass
    finally:
        try:
            writer.close()
        except OSError:
            pass


def build_101_response(header_bytes: bytes) -> bytes:
    ws_key = None
    for line in header_bytes.decode("latin-1", errors="ignore").split("\r\n"):
        if line.lower().startswith("sec-websocket-key:"):
            ws_key = line.split(":", 1)[1].strip()
            break

    headers = [
        "HTTP/1.1 101 Switching Protocols",
        "Upgrade: websocket",
        "Connection: Upgrade",
    ]
    if ws_key:
        accept = base64.b64encode(
            hashlib.sha1((ws_key + WS_GUID).encode("ascii")).digest()
        ).decode("ascii")
        headers.append(f"Sec-WebSocket-Accept: {accept}")

    return ("\r\n".join(headers) + "\r\n\r\n").encode("ascii")


async def handle_client(
    client_reader: asyncio.StreamReader, client_writer: asyncio.StreamWriter
) -> None:
    target_writer = None
    try:
        header = await asyncio.wait_for(client_reader.readuntil(b"\r\n\r\n"), timeout=10)
    except Exception:
        client_writer.close()
        return

    try:
        target_reader, target_writer = await asyncio.wait_for(
            asyncio.open_connection(TARGET_HOST, TARGET_PORT), timeout=10
        )
    except Exception:
        client_writer.close()
        return

    client_writer.write(build_101_response(header))
    await client_writer.drain()

    t1 = asyncio.create_task(pipe(client_reader, target_writer))
    t2 = asyncio.create_task(pipe(target_reader, client_writer))
    await asyncio.wait({t1, t2}, return_when=asyncio.FIRST_COMPLETED)
    t1.cancel()
    t2.cancel()


async def main() -> None:
    server = await asyncio.start_server(handle_client, LISTEN_HOST, LISTEN_PORT, reuse_address=True)
    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop_event.set)
        except NotImplementedError:
            pass

    async with server:
        await stop_event.wait()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        sys.exit(0)
