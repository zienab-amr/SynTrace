"""Ephemeral loopback TLS for the mobile SDK's WebSocket client."""
import asyncio
import ssl
import sys


async def proxy(reader, writer):
    upstream, remote = await asyncio.open_connection("127.0.0.1", 7880)

    async def pump(source, destination):
        try:
            while data := await source.read(65536):
                destination.write(data)
                await destination.drain()
        finally:
            destination.close()

    await asyncio.gather(pump(reader, remote), pump(upstream, writer), return_exceptions=True)


async def serve():
    tls = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    tls.load_cert_chain(*sys.argv[1:])
    async with await asyncio.start_server(proxy, "127.0.0.1", 17880, ssl=tls) as server:
        await server.serve_forever()


if __name__ == "__main__":
    asyncio.run(serve())
