# GPIO numbering audit

Native facts from orp-test, kernel 6.18.50+rpt-rpi-v8, `CONFIG_GPIO_SYSFS` and `GPIO_CDEV` enabled:

- `gpiochip0` `pinctrl-bcm2835` base 512, 54 lines. BCM n is sysfs 512+n. BCM 26 is sysfs 538 and GPIOD line 26 on `/dev/gpiochip0`.
- `gpiochip1` is the firmware expander, base 566, 8 lines (BT, WiFi, power). It is not an MCP23017. Valid sysfs ids on this board are 512–573.
- The live ICS Pi Repeater 1X database stores RX 26 and TX 498. 498 is the old MCP23017 GPA2 id from base 496. No MCP23017 is attached.
- `repeaterDTMF_disable_pin=1234` is a DTMF code (`ONLINE_CMD`). It is not a GPIO.

A stored number is translated at publish time from the chip label and base under `/sys/class/gpio`. The code does not hard-code 512 or 496 as the live base. SvxLink 26.05 opens built-in lines with `PTT_TYPE=GPIOD` and `SQL_DET=GPIOD` (`PTT_GPIOD_CHIP` / `SQL_GPIOD_CHIP` = `/dev/gpiochipN`, line = the BCM or MCP offset, `!` when active low). `gpio.conf` carries only the translated sysfs id. `svxlink_gpio_up` and `svxlink_gpio_down` translate again before writing `/sys/class/gpio/export`, and they refuse a 496–511 id when no chip label contains `mcp23017`.

| Source | Number space it assumed | Correct on Trixie 6.x / Pi 3B+ | Fix |
| --- | --- | --- | --- |
| `includes/board_definitions.php` ICS RX 26, 23 | BCM line offset | Yes, as GPIOD line n and sysfs 512+n | Stored number kept. Publish translates. |
| ICS TX 498, 499 and prototype 498, 499 | Legacy MCP23017 sysfs, base 496 | No. Base 496 is not this kernel. | Offset is n−496. Live base comes from a chip whose label contains `mcp23017`. Absent chip: UI names the pin and MCP23017, and svxlink is not restarted. |
| ICS comments CTCSS 24, 25, 13, 27 | BCM, not generated | Yes, as comments only | Not configured. |
| F5UII/F8ASB ports 19, 16, 18, 17 | BCM | Yes | GPIOD line, sysfs base+n. |
| F5UII relays 20–23 | BCM | Yes | gpio.conf sysfs base+n. Not the firmware chip. |
| Richard Neese ports 23, 24, 25, 18 | BCM | Yes | GPIOD line, sysfs base+n. |
| `GpioMap.php` 0–27 | BCM header candidate, gpiochip0 line | Yes | Unchanged classification. Publish reads the SoC label. |
| `GpioMap.php` 496–511 | Conditional MCP offset if base was 496 | The offset is right. The base is not. | Base is the labeled chip's base, or the pin is refused. |
| `GpioMap.php` other integers | Unresolved | Yes | Still unresolved. Not exported. |
| ICS manual baseline 506, 507, GPA 496–503 | Display only, legacy MCP ids | Not a live base | Not programmed. Same offset rule if a labeled chip appears. |
| `ports.rxGPIO` / `ports.txGPIO` | Stored BCM or legacy MCP id | The stored id is the name. The old sysfs write was wrong. | `SVXLink::build_rx` / `build_tx` emit GPIOD. |
| `gpio_pins` | Same stored ids, written as `gpioN` | No for N=26 or N=498 | `SVXLink_GPIO` writes `gpio` + live sysfs id, or omits the pin. |
| `SVXLink.php` `PTT_TYPE` / `PTT_PORT` / `PTT_PIN` | Sysfs `GPIO` / `gpioN` | No | `PTT_TYPE=GPIOD`, chip and line. `PTT_PORT` and `PTT_PIN` are not written. |
| `SVXLink.php` `SQL_DET` / `GPIO_SQL_PIN` | Sysfs `GPIO` | No | `SQL_DET=GPIOD` plus chip and line. CTCSS stays CTCSS and does not add a GPIO pin. VOX stays VOX. |
| `repeaterDTMF_disable_pin` | DTMF `ONLINE_CMD` | Yes. Not a GPIO. | Left as a DTMF code. |
| `svxlink_gpio_up` / `svxlink_gpio_down` | Raw decimal to `export` | No | New scripts translate from chip label and base, then export. Installed at `/usr/local/sbin`. |
| `orp_helper` gpio verbs | Default `/usr/sbin/svxlink_gpio_down` | That path is absent on orp-test | Allowlist `/usr/local/sbin` then `/usr/sbin`. Root-owned, not a symlink, not group or world writable. |
| `functions/svxlink_update.php` | Ran the missing sysfs scripts and blocked restart | The refusal was the missing binary, then the wrong ids | GPIOD lines do not need the scripts. A script failure does not block restart when no PTT or COS pin depends on sysfs. A missing expander blocks and names the pin. |
| `gpio.php` map | Classifies; said activation is not applied | Classification was right | Publish column shows the GPIOD line or the missing MCP23017. |
| `ports.php` status | Said `PTT_TYPE` stays `NONE` | No | Says a BCM pin is a GPIOD line. |
| `advanced.php` help | Taught `gpio22` for BCM 22 | No | Says `gpioN` is a sysfs id. The advanced textarea is still copied as written. |
| AlertMode, NetMode, DVR | Not in this tree | No GPIO numbers here | `TTS-SETUP.md` names AlertMode and NetMode for speech only. |
| Tcl under this tree | No GPIO reads | Yes | Courtesy `playFile` is the published share copy, not a GPIO. |
| Tests that hardcoded `gpio18` / `PTT_PIN` | Base-0 sysfs | No | Publish test expects GPIOD line 18 and sysfs `gpio530` when base is 512. |

Counts: 24 sources. 16 now publish or export a translated id, or stop teaching a base-0 name. 6 keep a stored or display-only number that was already the right name (BCM offset, MCP offset, unresolved, or the DTMF code). AlertMode, NetMode, and DVR are not in this tree. No Tcl file here reads a GPIO.
