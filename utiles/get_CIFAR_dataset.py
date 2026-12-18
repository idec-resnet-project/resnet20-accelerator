"""Download and extract the official CIFAR-10 test split for the on-board TB."""

from hashlib import sha256
from io import BytesIO
from pathlib import Path
from shutil import copyfileobj
import sys
from tempfile import TemporaryDirectory
from urllib.request import urlopen

from PIL import Image
import pyarrow.parquet as parquet


TEST_URL = (
    "https://huggingface.co/datasets/uoft-cs/cifar10/resolve/main/plain_text/"
    "test-00000-of-00001.parquet?download=true"
)
TEST_SHA256 = "841389e6f2d64f28bf17310e430aebac20ec3ba611a3c5e231dc93c645ce84de"
CLASS_COUNT = 10
IMAGES_PER_CLASS = 1000
IMAGE_COUNT = CLASS_COUNT * IMAGES_PER_CLASS
ROOT = Path(__file__).resolve().parents[1]
OUTPUT = ROOT / "resnet20-accelerator" / "tb" / "on-board" / "img_10000"


def image_name(label, index):
    return f"{label}_{index:04d}.png"


def extract_dataset(dataset, destination):
    counts = [0] * CLASS_COUNT
    with parquet.ParquetFile(dataset) as source:
        if source.metadata.num_rows != IMAGE_COUNT:
            raise ValueError(f"Expected {IMAGE_COUNT} test rows.")
        for batch in source.iter_batches(batch_size=256, columns=["img", "label"]):
            for row in batch.to_pylist():
                label = row["label"]
                if not isinstance(label, int) or not 0 <= label < CLASS_COUNT:
                    raise ValueError(f"Invalid CIFAR-10 label: {label!r}")
                index = counts[label]
                if index >= IMAGES_PER_CLASS:
                    raise ValueError(f"Too many images for class {label}.")
                with Image.open(BytesIO(row["img"]["bytes"])) as image:
                    if image.size != (32, 32):
                        raise ValueError(f"Invalid image dimensions for class {label}, index {index}.")
                    image.convert("RGB").save(destination / image_name(label, index))
                counts[label] += 1
    if counts != [IMAGES_PER_CLASS] * CLASS_COUNT:
        raise ValueError(f"Unexpected image counts by class: {counts}")


def main():
    if OUTPUT.exists():
        expected = {
            image_name(label, index)
            for label in range(CLASS_COUNT)
            for index in range(IMAGES_PER_CLASS)
        }
        if OUTPUT.is_dir() and {p.name for p in OUTPUT.glob("*.png") if p.is_file()} == expected:
            print(f"CIFAR-10 test images already prepared: {OUTPUT}")
            return
        raise ValueError(f"Existing directory is incomplete: {OUTPUT}. Move it before retrying.")

    with TemporaryDirectory(prefix=".cifar10-", dir=OUTPUT.parent) as temp_dir:
        temp = Path(temp_dir)
        dataset = temp / "test.parquet"
        print("Downloading the CIFAR-10 test split...", flush=True)
        with urlopen(TEST_URL, timeout=60) as response, dataset.open("wb") as download:
            copyfileobj(response, download)
        if sha256(dataset.read_bytes()).hexdigest() != TEST_SHA256:
            raise ValueError("CIFAR-10 test split SHA-256 mismatch.")

        images = temp / OUTPUT.name
        images.mkdir()
        extract_dataset(dataset, images)
        images.rename(OUTPUT)
    print(f"Prepared {IMAGE_COUNT} CIFAR-10 test images: {OUTPUT}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError) as exc:
        sys.exit(f"ERROR: {exc}")
