"""Display serial output and save it to a text file. Requires pyserial."""

import argparse
from pathlib import Path
import sys

import serial


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", help="Serial port, for example COM5")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--output", type=Path, default="resnet20-accelerator/hw/uart.log")
    args = parser.parse_args()
    try:
        with serial.Serial(args.port, args.baud) as uart, args.output.open("wb", buffering=0) as log:
            print(f"UART ready: {args.port} -> {args.output.resolve()}", flush=True)
            while True:
                data = uart.read(uart.in_waiting or 1)
                log.write(data)
                sys.stdout.buffer.write(data)
                sys.stdout.buffer.flush()
    except KeyboardInterrupt:
        return 0
    except (OSError, ValueError) as exc:
        print(f"UART capture failed: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
