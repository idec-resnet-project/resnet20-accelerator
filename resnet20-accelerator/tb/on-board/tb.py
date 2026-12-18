"""Send CIFAR-10 images over UART and score the returned class indices."""

import argparse
from pathlib import Path
import sys
from time import perf_counter

from PIL import Image
import serial


ROOT = Path(__file__).resolve().parent
COMMAND_PREFIX = b";"

IMAGE_DIR = ROOT / "img_10000"
DEFAULT_IMAGE_COUNT = 100
MAX_IMAGE_COUNT = 10_000


def load_images(count=DEFAULT_IMAGE_COUNT):
    if not 1 <= count <= MAX_IMAGE_COUNT:
        raise ValueError(
            f"Image count must be between 1 and {MAX_IMAGE_COUNT}."
        )

    by_class = [[] for _ in range(10)]

    for path in sorted(IMAGE_DIR.glob("*.png")):
        label, separator, sample = path.stem.partition("_")

        if (
            len(label) != 1
            or label not in "0123456789"
            or (separator and not sample.isdigit())
        ):
            raise ValueError(
                f"Expected a CIFAR-10 label filename: {path.name}"
            )

        by_class[int(label)].append(path)

    # Read one image from each class per round.
    per_class, remainder = divmod(count, len(by_class))

    if any(
        len(paths) < per_class + (label < remainder)
        for label, paths in enumerate(by_class)
    ):
        raise ValueError(
            f"Not enough class-balanced images in {IMAGE_DIR} "
            f"for --count {count}. "
            "Run install.bat to prepare the dataset."
        )

    candidates = (
        (label, paths[index])
        for index in range(per_class + bool(remainder))
        for label, paths in enumerate(by_class)
        if index < per_class or label < remainder
    )

    images = []

    for label, path in candidates:
        with Image.open(path) as image:
            if image.size != (32, 32):
                raise ValueError(
                    f"Expected a 32x32 image: {path.name}"
                )

            payload = b"".join(
                channel.tobytes()
                for channel in image.convert("RGB").split()
            )

        images.append((path.name, label, payload))

    return images


def read_command(uart):
    command = uart.read(1)

    while command == COMMAND_PREFIX:
        command = uart.read(1)

    if command == b"E":
        raise ValueError("Board reported a model error (;E).")

    return command


def wait_for_start(uart):
    while True:
        if uart.read(1) == COMMAND_PREFIX and read_command(uart) == b"s":
            return


def read_index(uart):
    while True:
        byte = uart.read(1)

        if byte in (b"\r", b"\n"):
            continue

        if byte == COMMAND_PREFIX:
            command = read_command(uart)
            raise ValueError(
                f"Unexpected UART command: {command!r}"
            )

        if b"0" <= byte <= b"9":
            return int(byte)

        if byte[0] <= 9:
            return byte[0]

        raise ValueError(
            f"Invalid UART class byte: 0x{byte[0]:02x}"
        )


def read_ps_report(uart):
    if uart.read(1) != COMMAND_PREFIX or read_command(uart) != b"r":
        raise ValueError("Expected the PS timing report (;r).")

    while True:
        line = uart.readline()

        if not line.endswith(b"\n"):
            raise ValueError("Incomplete PS timing report.")

        line = line.rstrip(b"\r\n")

        if line == COMMAND_PREFIX + b"d":
            return

        yield line.decode("ascii")


def main():
    parser = argparse.ArgumentParser(description=__doc__)

    parser.add_argument(
        "port",
        help="Serial port, for example COM5"
    )

    parser.add_argument(
        "--count",
        type=int,
        default=DEFAULT_IMAGE_COUNT,
        help="Number of class-balanced images to test (default: %(default)s)"
    )

    parser.add_argument(
        "--baud",
        type=int,
        default=115200
    )

    parser.add_argument(
        "--output",
        type=Path,
        default=ROOT / "tb.log"
    )

    args = parser.parse_args()

    with args.output.open("w", encoding="utf-8") as log:

        def report(message):
            print(message, flush=True)
            print(message, file=log, flush=True)

        try:
            images = load_images(args.count)

            with serial.Serial(args.port, args.baud) as uart:
                report(
                    f"Loaded {len(images)} images. "
                    f"Waiting for ';s' on {args.port}."
                )

                wait_for_start(uart)

                image_width = max(
                    12,
                    max(len(filename) for filename, _, _ in images)
                )

                prediction_row = (
                    f"{{:<{image_width}}}  "
                    "{{:>8}}  {{:>9}}  {{:>6}}"
                ).replace("{{", "{").replace("}}", "}")

                header = prediction_row.format(
                    "Image",
                    "Expected",
                    "Predicted",
                    "Result"
                )

                divider = "-" * len(header)

                report("")
                report(header)
                report(divider)

                correct = 0
                total_response_time = 0.0

                for filename, label, payload in images:
                    uart.write(COMMAND_PREFIX + b"i" + payload)
                    uart.flush()

                    sent = perf_counter()

                    predicted = read_index(uart)

                    total_response_time += perf_counter() - sent

                    passed = predicted == label
                    correct += passed

                    result = "" if passed else "FAIL"

                    report(
                        prediction_row.format(
                            filename,
                            label,
                            predicted,
                            result
                        ).rstrip()
                    )

                report(divider)

                average_fps = len(images) / total_response_time

                report(
                    f"Correct: {correct}/{len(images)}  "
                    f"Accuracy: {correct / len(images):.1%}  "
                    f"Average FPS: {average_fps:.2f}"
                )

                uart.write(COMMAND_PREFIX + b"r")
                uart.flush()

                for line in read_ps_report(uart):
                    report(line)

        except KeyboardInterrupt:
            report("Interrupted.")
            return 130

        except (OSError, ValueError) as exc:
            report(f"Test stopped: {exc}")
            return 1

    return 0


if __name__ == "__main__":
    sys.exit(main())