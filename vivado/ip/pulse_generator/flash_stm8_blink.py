"""STM8S003F3 programming and EBAZ4205 timing reference configuration.

Uses the project-local stm8flash executable by default, then falls back to PATH.
Subprocess failures are raised as subprocess.CalledProcessError.
"""

import json
import shutil
import subprocess
import tempfile
from http import HTTPStatus
from io import BytesIO
from pathlib import Path
from threading import Lock
from urllib.error import HTTPError
from urllib.parse import urlencode, urlsplit
from urllib.request import Request, urlopen


FLASH_SIZE = 8 * 1024
ROP_ENABLED_VALUE = 0xAA
OPTION_BYTES_SIZE = 11
PULSE_GENERATOR_URL = "http://192.168.0.27:8080/cgi-bin/registers?output=l19"


class STM8Flash:
    """Operate on an STM8S003F3 using an ST-LINK/V2 programmer."""

    def __init__(self, executable=None, programmer="stlinkv2", part="stm8s003f3"):
        if executable is None:
            local_executable = Path(__file__).resolve().parent / "stm8flash"
            executable = local_executable if local_executable.is_file() else "stm8flash"
        resolved = shutil.which(str(executable))
        if resolved is None:
            raise FileNotFoundError(f"stm8flash executable not found: {executable}")
        self.executable = resolved
        self.programmer = programmer
        self.part = part

    def _run(self, *arguments):
        command = [self.executable, "-c", self.programmer, "-p", self.part]
        command.extend(str(argument) for argument in arguments)
        subprocess.run(command, check=True, capture_output=True)

    def reset(self):
        """Reset the target."""
        self._run("-R")

    def erase_flash(self):
        """Erase the 8 KiB program flash without changing option bytes or EEPROM.

        stm8flash has no flash-erase command, so write and verify an all-0xFF image.
        The device must be unprotected for this operation.
        """
        with tempfile.TemporaryDirectory() as directory:
            image = Path(directory) / "empty_flash.bin"
            image.write_bytes(bytes([0xFF]) * FLASH_SIZE)
            self._run("-s", "flash", "-w", image)
            self._run("-s", "flash", "-v", image)

    def set_rop(self):
        """Enable read-out protection by writing OPT0 at 0x4800 to 0xAA.

        This can make subsequent flash reads fail.
        """
        with tempfile.TemporaryDirectory() as directory:
            option_byte = Path(directory) / "rop.bin"
            option_byte.write_bytes(bytes([ROP_ENABLED_VALUE]))
            self._run("-s", "opt", "-b", "1", "-w", option_byte)

    def clear_rop(self):
        """Disable ROP with stm8flash -u.

        This resets all option bytes to factory defaults and erases program
        flash; data EEPROM may also be affected. Back up first.
        """
        self._run("-u")

    def read_rop_status(self):
        """Return whether ROP is enabled on this STM8S003F3.

        With ROP enabled, this ST-LINK/stm8flash pair returns 0x71 for every
        option byte instead of exposing OPT0. Reject other invalid reads.
        """
        with tempfile.TemporaryDirectory() as directory:
            option_bytes = Path(directory) / "options.bin"
            self._run("-s", "opt", "-b", str(OPTION_BYTES_SIZE), "-r", option_bytes)
            data = option_bytes.read_bytes()
        if len(data) != OPTION_BYTES_SIZE:
            raise IOError(f"Expected {OPTION_BYTES_SIZE} option bytes, received {len(data)}")
        if data == b"\x71" * OPTION_BYTES_SIZE:
            return True
        if any(data[index] ^ data[index + 1] != 0xFF for index in range(1, 10, 2)):
            raise IOError(f"Invalid option-byte read: {data.hex()}")
        return data[0] == ROP_ENABLED_VALUE

    def read_flash(self):
        """Read and return the complete 8 KiB program flash as bytes."""
        with tempfile.TemporaryDirectory() as directory:
            image = Path(directory) / "flash.bin"
            self.read_flash_to_file(image)
            return image.read_bytes()

    def read_flash_to_file(self, path):
        """Save the complete 8 KiB program flash to a raw .bin file."""
        destination = Path(path)
        if destination.suffix.lower() != ".bin":
            raise ValueError("Flash output path must end in .bin")
        if self.read_rop_status():
            raise PermissionError("Cannot read flash while ROP is enabled")
        self._run("-s", "flash", "-b", str(FLASH_SIZE), "-r", destination)
        size = destination.stat().st_size
        if size != FLASH_SIZE:
            raise IOError(f"Expected {FLASH_SIZE} flash bytes, received {size}")
        return destination

    def write_flash_from_file(self, path, verify=True):
        """Write a full 8 KiB raw .bin image; verify it by default."""
        image = Path(path)
        if image.suffix.lower() != ".bin":
            raise ValueError("Flash input path must end in .bin")
        size = image.stat().st_size
        if size != FLASH_SIZE:
            raise ValueError(f"Flash image must be {FLASH_SIZE} bytes, received {size}")
        self._run("-s", "flash", "-w", image)
        if verify:
            self._run("-s", "flash", "-v", image)


class PulseGenerator:
    """Configure the EBAZ4205 over HTTP or a persistent WebSocket URL."""

    def __init__(self, url=PULSE_GENERATOR_URL, *, channel=None, timeout=5):
        self.url = url
        self.timeout = timeout
        self._socket = None
        self._socket_url = None
        self._socket_lock = Lock()
        if channel is not None:
            self.select_channel(channel)

    def select_channel(self, channel):
        """Route subsequent requests to channel 1 (L19) or channel 2 (L20)."""
        if type(channel) is not int or channel not in (1, 2):
            raise ValueError("channel must be 1 (L19) or 2 (L20)")
        output = "l19" if channel == 1 else "l20"
        self.url = urlsplit(self.url)._replace(query=f"output={output}").geturl()

    def _post(self, fields):
        url = urlsplit(self.url)
        if url.scheme in ("ws", "wss"):
            return self._post_websocket(url, fields)
        request = Request(
            self.url,
            data=urlencode(fields).encode("ascii"),
            headers={
                "Content-Type": "application/x-www-form-urlencoded",
                "X-Pulse-Request": "1",
            },
            method="POST",
        )
        with urlopen(request, timeout=self.timeout) as response:
            return json.load(response)

    def _post_websocket(self, url, fields):
        from websockets.sync.client import connect

        endpoint = url._replace(query="", fragment="").geturl()
        message = json.dumps({"query": url.query, "body": urlencode(fields)})
        with self._socket_lock:
            if self._socket is None or self._socket_url != endpoint:
                self._close_socket()
                self._socket = connect(
                    endpoint, additional_headers={"X-Pulse-Request": "1"},
                    open_timeout=self.timeout, close_timeout=1, compression=None,
                )
                self._socket_url = endpoint
            try:
                self._socket.send(message)
                response = json.loads(self._socket.recv(timeout=self.timeout))
                status, body = response["status"], response["body"]
            except BaseException:
                # A lost reply may follow an EXEC write. Never replay that request.
                self._close_socket()
                raise
        if status != HTTPStatus.OK:
            raise HTTPError(
                url.geturl(), status, HTTPStatus(status).phrase,
                {"Content-Type": "application/json"}, BytesIO(json.dumps(body).encode()),
            )
        return body

    def _close_socket(self):
        if self._socket is not None:
            connection, self._socket = self._socket, None
            connection.close()

    def close(self):
        """Release the persistent WebSocket connection."""
        with self._socket_lock:
            self._close_socket()

    def __enter__(self):
        return self

    def __exit__(self, exc_type, exc_value, traceback):
        self.close()

    @staticmethod
    def _validate_register(name, value, maximum):
        if (
            isinstance(value, bool)
            or not isinstance(value, int)
            or not 0 <= value <= maximum
        ):
            raise ValueError(f"{name} must be an integer from 0 to {maximum}")

    def set_real_guard_interval(self, guard_interval=100):
        """Set the selected channel's real-input guard in 20 ns cycles."""
        self._validate_register("guard_real", guard_interval, 0xFFFFFFFF)
        return self._post({"guard_real": guard_interval})

    def set_virtual_guard_interval(self, guard_interval=100):
        """Set the selected channel's virtual-input guard in 20 ns cycles."""
        self._validate_register("guard_virtual", guard_interval, 0xFFFFFFFF)
        return self._post({"guard_virtual": guard_interval})

    def trigger(self):
        """Submit EXEC on the selected channel and return the board settings.

        Requires control=6 and a nonzero pulse width. The FPGA can suppress
        the pulse while the output is busy or its virtual guard is active.
        """
        return self._post({"exec": 1})

    def configure(
        self, duration_a, *, duration_b=3, polarity=0, control=2, guard_interval=100
    ):
        """Apply the selected input's guard and return the applied output settings.

        Timing values are in 20 ns cycles. Control bit 2 selects the virtual
        input. With control=2, duration_a is the real-input trigger delay and
        duration_b is the pulse width. With control=6, EXEC starts the pulse
        immediately and duration_b still sets the width.
        The guard is written first and stays applied if the output write fails.
        """
        self._validate_register("duration_a", duration_a, 0xFFFF)
        self._validate_register("duration_b", duration_b, 0xFFFF)
        self._validate_register("polarity", polarity, 3)
        self._validate_register("control", control, 7)

        if control & 4:
            self.set_virtual_guard_interval(guard_interval)
        else:
            self.set_real_guard_interval(guard_interval)
        return self._post(
            {
                "duration_a": duration_a,
                "duration_b": duration_b,
                "polarity": polarity,
                "control": control,
            }
        )
