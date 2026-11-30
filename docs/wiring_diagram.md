# Wiring diagram (Raspberry Pi Zero W, BCM numbering)

> ⚠ **The HC-SR04 Echo pin outputs 5 V. Raspberry Pi GPIO pins are 3.3 V only. Never connect Echo
> directly.** Use the 1 kΩ / 2 kΩ divider below (or a level shifter).

```
                 Raspberry Pi Zero W (40-pin header)
                 ┌─────────────────────────────────────┐
     5V  pin 2 ──┤●  HC-SR04 VCC                        │
    GND  pin 6 ──┤●  common GND (sensor, MCP3008, LED)  │
 GPIO23 pin 16 ──┤●  → HC-SR04 TRIG (3.3V is enough)    │
 GPIO24 pin 18 ──┤●  ← HC-SR04 ECHO via voltage divider │
 GPIO18 pin 12 ──┤●  → 330Ω → LED anode (LED cathode → GND)
   3V3  pin 1  ──┤●  MCP3008 VDD + VREF, LDR top        │
 GPIO11 pin 23 ──┤●  SCLK → MCP3008 CLK (13)            │
 GPIO9  pin 21 ──┤●  MISO ← MCP3008 DOUT (12)           │
 GPIO10 pin 19 ──┤●  MOSI → MCP3008 DIN (11)            │
 GPIO8  pin 24 ──┤●  CE0  → MCP3008 CS/SHDN (10)        │
                 └─────────────────────────────────────┘
```

## HC-SR04 Echo voltage divider
```
HC-SR04 ECHO ──[ R1 = 1kΩ ]──┬────────► GPIO24 (pin 18)
                             │
                        [ R2 = 2kΩ ]
                             │
                            GND
Vout = 5V × 2k / (1k + 2k) = 3.33V ✔
```
(Two 1 kΩ resistors in series also make the 2 kΩ. A 1k/1.8k pair, giving 3.2 V, also works.)

## LDR with MCP3008 (default, `LIGHT_SENSOR_MODE="mcp3008"`)
```
3V3 ──[ LDR ]──┬──► MCP3008 CH0 (pin 1)
               │
          [ 10kΩ ]
               │
              GND
MCP3008: VDD(16)=3V3, VREF(15)=3V3, AGND(14)=GND, DGND(9)=GND
```
More light lowers the LDR's resistance, so CH0 reads higher (≈ 0–1023 → 0.0–1.0 in software). Enable SPI with `raspi-config`.

## Alternative: digital LDR module (`LIGHT_SENSOR_MODE="digital"`)
```
Module VCC → 3V3 (pin 1)   GND → GND   DO → GPIO17 (pin 11)
```
Power it from **3.3 V**, so that DO stays at 3.3 V logic. Set the threshold with the module's potentiometer.

## LED
A single LED: GPIO18 → 330 Ω → LED → GND (~4 mA).
**For an LED strip or a bright lamp**, do not drive it from GPIO. Use an NPN transistor (2N2222, base through
1 kΩ from GPIO18, emitter to GND, load between +5 V and the collector) or a logic-level MOSFET module.

## Parts list
Raspberry Pi Zero W · HC-SR04 · LDR (GL5528) · MCP3008 · LED + 330 Ω · 1 kΩ + 2 kΩ resistors · 10 kΩ resistor ·
breadboard and jumpers · 5 V 2.5 A supply.
