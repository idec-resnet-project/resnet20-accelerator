"""Send CIFAR-10 images over UART and score the returned class indices."""

import argparse
from pathlib import Path
import sys
from time import perf_counter

from PIL import Image
import serial


ROOT = Path(__file__).resolve().parent


def load_images():
    images = []
    for path in sorted((ROOT / "img").glob("*.png")):
        label, separator, sample = path.stem.partition("_")
        if len(label) != 1 or label not in "0123456789" or (separator and not sample.isdigit()):
            raise ValueError(f"Expected a CIFAR-10 label filename: {path.name}")
        with Image.open(path) as image:
            if image.size != (32, 32):
                raise ValueError(f"Expected a 32x32 image: {path.name}")
            payload = b"".join(channel.tobytes() for channel in image.convert("RGB").split())
        images.append((path.name, int(label), payload))
    if not images:
        raise ValueError(f"No PNG images in {ROOT / 'img'}")
    return images


def read_index(uart):
    while True:
        byte = uart.read(1)
        if byte in (b"\r", b"\n"):
            continue
        if b"0" <= byte <= b"9":
            return int(byte)
        if byte[0] <= 9:
            return byte[0]
        raise ValueError(f"Invalid UART class byte: 0x{byte[0]:02x}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("port", help="Serial port, for example COM5")
    parser.add_argument("--baud", type=int, default=115200)
    parser.add_argument("--output", type=Path, default=ROOT / "tb.log")
    args = parser.parse_args()

    with args.output.open("w", encoding="utf-8") as log:
        def report(message):
            print(message, flush=True)
            print(message, file=log, flush=True)

        try:
            images = load_images()
            with serial.Serial(args.port, args.baud) as uart:
                report(f"Loaded {len(images)} images. Waiting for 's' on {args.port}.")
                while uart.read(1) != b"s":
                    pass

                correct = 0
                total_response_time = 0.0
                for filename, label, payload in images:
                    uart.write(payload)
                    uart.flush()
                    sent = perf_counter()
                    predicted = read_index(uart)
                    total_response_time += perf_counter() - sent
                    correct += predicted == label
                    report(f"{filename}  expected={label}  predicted={predicted}")
                average_fps = len(images) / total_response_time
                report(f"Correct: {correct}/{len(images)}  Accuracy: {correct / len(images):.1%}  "
                       f"Average FPS: {average_fps:.2f}")
        except KeyboardInterrupt:
            report("Interrupted.")
            return 130
        except (OSError, ValueError) as exc:
            report(f"Test stopped: {exc}")
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
