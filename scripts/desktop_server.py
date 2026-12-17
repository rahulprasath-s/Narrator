"""Serve the built studio for as long as the desktop app holds stdin open."""

import errno
import os
import socket
import sys
from pathlib import Path
from threading import Thread


def exit_on_window_close():
    os.read(sys.stdin.fileno(), 1)
    # Closing the app also cancels in-flight inference and releases the port.
    os._exit(0)


def main():
    Thread(target=exit_on_window_close, daemon=True).start()

    root = Path(__file__).resolve().parents[1]
    sys.path.insert(0, str(root))
    import uvicorn

    config = uvicorn.Config("api:app", host="127.0.0.1", port=8000)
    with socket.socket() as listener:
        listener.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            listener.bind((config.host, config.port))
        except OSError as error:
            if error.errno == errno.EADDRINUSE:
                print("0", flush=True)
                return
            raise

        config.load()
        listener.listen(config.backlog)
        print("1", flush=True)
        os.dup2(sys.stderr.fileno(), sys.stdout.fileno())
        uvicorn.Server(config).run(sockets=[listener])


if __name__ == "__main__":
    main()
