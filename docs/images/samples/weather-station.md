# Weather Station

A small weather station on a Raspberry Pi Pico W: temperature, humidity and pressure every minute, sent to a dashboard over MQTT.

## Parts

| Part | Count | Note |
|---|---:|---|
| Raspberry Pi Pico W | 1 | the brain |
| BME280 sensor | 1 | I²C, address `0x76` |
| 18650 cell + holder | 1 | about 9 days per charge |

## Wiring

```mermaid
flowchart LR
  Sensor[BME280] -- I2C --> Pico[Pico W]
  Pico -- Wi-Fi --> Broker[(MQTT broker)]
  Broker --> Dash[Dashboard]
```

## Reading the sensor

```python
from machine import I2C, Pin
import bme280

i2c = I2C(0, sda=Pin(4), scl=Pin(5))
sensor = bme280.BME280(i2c=i2c)
print(sensor.values)  # ('21.4C', '1013hPa', '48%')
```

- [x] Case printed (PETG, 0.2 mm layers)
- [ ] Solar panel

> **Tip:** the dew point is $T_d \approx T - \frac{100 - RH}{5}$.
