# AXI pulse generator

The Vivado block design instantiates `pulse_generator_axi` on Zynq `M_AXI_GP0` at physical address `0x43C00000`. It runs from `FCLK_CLK0` at 50 MHz, so one register count is one 20 ns clock cycle. The 16-bit counts span 0 through 65535 cycles (up to 1.3107 ms).

Channel 1 uses real trigger input **J20** and output **L19**, on EBAZ4205 DATA2 connector pins **14** and **16**, respectively. Channel 2 uses real trigger input **J18**, output **L20**, and complementary output **L17**. The XDC assigns all five pins `LVCMOS33`. Each channel also has a virtual input driven by its own `EXEC` register.

## Registers

Each output has its own register bank. All registers occupy a 32-bit AXI word and writes honor AXI byte strobes. Each `CONTROL[1]` independently enables pulse generation for its output and resets to 0.

| L19 offset | L20 offset | Name | Bits | Reset | Single mode | Continuous mode |
| --- | --- | --- | --- | ---: | --- | --- |
| `0x00` | `0x20` | `DURATION_A` | 15:0 | 0 | Delay after the synchronized input edge | Output ON cycles |
| `0x04` | `0x24` | `DURATION_B` | 15:0 | 1 | Output pulse width | Output OFF cycles |
| `0x08` | `0x28` | `POLARITY` | 0 | 0 | Trigger on a falling edge when set | Ignored |
| `0x08` | `0x28` | `POLARITY` | 1 | 0 | Active-low output when set | Active-low output when set |
| `0x0C` | `0x2C` | `CONTROL` | 0 | 0 | Set to 0 | Set to 1 |
| `0x0C` | `0x2C` | `CONTROL` | 1 | 0 | Enable when 1 | Enable when 1 |
| `0x0C` | `0x2C` | `CONTROL` | 2 | 0 | Select real input when 0 or virtual input when 1 | Ignored |
| `0x10` | `0x30` | `EXEC` | 0 | 0 | Write 1 to trigger an immediate pulse with virtual input selected | Ignored |
| `0x14` | `0x34` | `GUARD_REAL` | 31:0 | 0 | Real input guard in cycles | Ignored |
| `0x18` | `0x38` | `GUARD_VIRTUAL` | 31:0 | 0 | Virtual input guard in cycles | Ignored |

Each guard holds an unsigned 32-bit count of 20 ns clock cycles, up to about 85.9 seconds. Reset and a value of zero disable the corresponding guard. Settings that previously used the shared guard at offset `0x40` should now use the guard register for the required channel and input.

`POLARITY[0]=0` selects a rising edge on the channel’s real input, and `POLARITY[0]=1` selects a falling edge. With `POLARITY[1]=0`, the corresponding pin drives high during a pulse and low while idle. Setting `POLARITY[1]=1` reverses those levels. A disabled pin remains configured as an output and drives its idle level, low for `POLARITY[1]=0` and high for `POLARITY[1]=1`.

L17 drives the inverse of L20 in both pulse modes and while channel 2 is idle or disabled. A disabled channel 2 drives L17 high with `POLARITY[1]=0` and low with `POLARITY[1]=1`. Use `output=l20` in the HTTP or WebSocket API to configure channel 2 and its complementary pin together.

Each real input passes through two flip-flops before edge detection. With real input selected in single-pulse mode, the delay starts at the recognized edge. Delay 0 starts the output pulse at that clock edge. The generator accepts a new trigger once the current delay and pulse have ended.

With virtual input selected in enabled single-pulse mode, an `EXEC` write starts a pulse when the output is idle and the virtual guard permits it. It bypasses the external delay and uses `DURATION_B` for the exact pulse width in clock cycles. `EXEC` reads as zero.

Each single-pulse start reloads the guard for the input that started it. A pulse due during that input’s guard window is dropped. The other input on the same channel and both inputs on the other channel keep their own timers. Switching inputs leaves those timers running. The guard preserves the width of a pulse already underway and applies only to single-pulse mode. A nonzero guard write sets the interval for the next start on that input. Writing zero also clears that input’s current window.

Continuous mode starts with the ON phase when enabled, then alternates ON and OFF phases. A zero pulse width in single mode suppresses the pulse. A zero ON or OFF count in continuous mode leaves the output inactive. A configuration write aborts the current cycle and restarts the addressed output with the new settings.

## Linux register access

For example, as root, configure a 2 µs delay and 1 µs output pulse triggered by a rising J20 edge:

```sh
devmem 0x43C0000C 32 0
devmem 0x43C00000 32 100
devmem 0x43C00004 32 50
devmem 0x43C00008 32 0
devmem 0x43C0000C 32 2
```

To send an immediate 1 µs pulse on L19, select its virtual input with `devmem 0x43C0000C 32 6`, then run `devmem 0x43C00010 32 1`. Add `0x20` to each address to apply the same sequence to L20.

Run `devmem 0x43C00014 32 50000` to require 1 ms between L19 pulses from J20, or `devmem 0x43C00018 32 50000` to set that interval for virtual input 1.

For a free-running output with 20 µs ON and 10 µs OFF:

```sh
devmem 0x43C0000C 32 0
devmem 0x43C00000 32 1000
devmem 0x43C00004 32 500
devmem 0x43C0000C 32 3
```

Boot the board with the updated bitstream packaged in `BOOT.BIN` before using `EXEC`.

## Web test page

The PetaLinux image includes `pulse-web`. It starts when Ethernet receives a DHCP lease and listens on that address on port 8080. Open [the Ethernet test page](http://192.168.0.27:8080/) from a PC on the same network. Substitute the board's current DHCP address if it changes.

Direct Ethernet access uses HTTP and lets clients that can reach the port control the generator, so use it on a trusted network.

For access through SSH, start the server with its default loopback address and forward the HTTP and WebSocket ports.

```sh
ssh -t -L 127.0.0.1:18080:127.0.0.1:8080 -L 127.0.0.1:18081:127.0.0.1:8081 \
  root@192.168.0.27 /usr/sbin/pulse-web
```

Open the test page while the SSH session is open. Choose a **Channel** and a **Trigger input**, then apply the settings. Use **Trigger pulse** with the virtual input selected in enabled single-pulse mode. Set the real and virtual guards independently for the selected channel. [Tunnel test page](http://127.0.0.1:18080/)

## HTTP API

Use `GET /cgi-bin/registers` to read settings and `POST /cgi-bin/registers` to change settings or send a trigger. The endpoint selects L19 by default. Use `?output=l19` or `?output=l20` to select an output explicitly.

Every `POST` requires the `X-Pulse-Request: 1` header and the exact content type `application/x-www-form-urlencoded`. Send one of the following bodies. Use decimal integers without leading zeros and keep the fields in the order shown.

| Form body | Effect |
| --- | --- |
| `duration_a=A&duration_b=B&polarity=P&control=C` | Apply settings for the selected output. Both durations are `0`–`65535` cycles. In single-pulse mode, `A` is the external trigger delay and `B` is the pulse width. In continuous mode, `A` and `B` are the ON and OFF times. |
| `guard_real=N` | Set the selected channel’s real input guard. `N` is `0`–`4294967295` cycles. `0` disables this guard and clears its current window. |
| `guard_virtual=N` | Set the selected channel’s virtual input guard over the same range. |
| `exec=1` | Submit an immediate virtual trigger for the selected channel. Requires `control=6` and a nonzero pulse width. |
| `disable=1` | Clear the selected channel’s enable bit and keep its mode, trigger selection, timing, and polarity. The pin continues to drive its configured idle level. |

`polarity` accepts `0`–`3`. Bit 0 selects the falling edge on the real input when set, and bit 1 selects active-low output when set. `control` accepts `0`–`7`. Bit 0 selects continuous mode, bit 1 enables pulses, and bit 2 selects the virtual input when set. Each cycle is 20 ns.

### Examples

The examples use the board’s Ethernet address. Set `pulse_api` to `http://127.0.0.1:18080/cgi-bin/registers` when using the SSH tunnel above.

```sh
pulse_api=http://192.168.0.27:8080/cgi-bin/registers

# Read L19 or L20.
curl "$pulse_api"
curl "$pulse_api?output=l20"

# Enable L20 for a 1 µs pulse from virtual input 2.
curl -H 'X-Pulse-Request: 1' \
  -d 'duration_a=0&duration_b=50&polarity=0&control=6' \
  "$pulse_api?output=l20"

# Set separate delays between starts for J18 and virtual input 2.
curl -H 'X-Pulse-Request: 1' -d 'guard_real=25000' \
  "$pulse_api?output=l20"
curl -H 'X-Pulse-Request: 1' -d 'guard_virtual=50000' \
  "$pulse_api?output=l20"

# Send a software trigger to L20, then disable pulse generation on L20.
curl -H 'X-Pulse-Request: 1' -d 'exec=1' \
  "$pulse_api?output=l20"
curl -H 'X-Pulse-Request: 1' -d 'disable=1' \
  "$pulse_api?output=l20"
```

### Responses

HTTP `200` returns the selected channel’s settings and both of its guard intervals as JSON. This example shows L20 after applying the settings and guards above.

```json
{
  "duration_a": 0,
  "duration_b": 50,
  "polarity": 0,
  "control": 6,
  "guard_real": 25000,
  "guard_virtual": 50000,
  "clock_hz": 50000000
}
```

For `exec=1`, HTTP `200` confirms the `EXEC` register write. The FPGA can still suppress the pulse while the output is busy or its virtual guard window is active.

Errors return a JSON object with an `error` message.

| Status | Cause |
| --- | --- |
| `400 Bad Request` | Invalid output selector, form data, or value range. |
| `403 Forbidden` | The request used an unexpected host or a `POST` omitted the required header value. |
| `405 Method Not Allowed` | The method is other than `GET` or `POST`. |
| `409 Conflict` | `exec=1` requires enabled single-pulse mode, a selected virtual input, and a nonzero width. |
| `415 Unsupported Media Type` | The `POST` content type differs from `application/x-www-form-urlencoded`. |
| `503 Service Unavailable` | The pulse registers could not be accessed. |

## WebSocket API

The `pulse-web` service also listens on port 8081. Use `ws://192.168.0.27:8081/cgi-bin/registers` on the board’s network or `ws://127.0.0.1:18081/cgi-bin/registers` through the SSH tunnel. The handshake requires `X-Pulse-Request: 1` and accepts non-browser clients. The browser control page continues to use the HTTP endpoint.

Send one JSON text message per request. Set `query` to the same output selector used by the HTTP API, such as `output=l20`, or omit it to select L19. Use the same form-encoded body as the HTTP API. Omit `body` or set it to `null` to read the registers.

```json
{"query": "output=l20", "body": "guard_virtual=50000"}
```

The reply includes `status` with the HTTP status code and `body` with the corresponding JSON object. Wait for the reply before sending the next request. A lost reply can follow a successful `EXEC` write.

### Python client

Install `websockets` version 12 or later in the client’s Python environment to use a WebSocket URL. Existing HTTP URLs still use the standard library. `PulseGenerator` keeps the same channel selection, configuration, guard, and trigger methods for both transports. API errors raise `urllib.error.HTTPError` on either transport.

```python
from flash_stm8_blink import PulseGenerator

with PulseGenerator("ws://192.168.0.27:8081/cgi-bin/registers", channel=2) as pulse:
    pulse.configure(duration_a=0, duration_b=3, control=6, guard_interval=50000)
    pulse.trigger()
```

The client reuses the connection across calls, including channel switches. Use the context manager or call `close()` to release it. After a connection failure, the next call can reconnect. The client sends each command once.

## Simulation

From the repository root:

```sh
iverilog -g2012 -Wall -s tb_pulse_generator_axi -o /tmp/ebaz-pulse-sim \
  vivado/ip/pulse_generator/rtl/pulse_generator_core.v \
  vivado/ip/pulse_generator/rtl/pulse_generator_axi.v \
  vivado/ip/pulse_generator/sim/tb_pulse_generator_axi.v
vvp /tmp/ebaz-pulse-sim
```
