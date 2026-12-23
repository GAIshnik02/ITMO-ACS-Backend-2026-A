from pathlib import Path

from mkdocs.structure.files import File


def on_files(files, config):
    root = Path(__file__).resolve().parent
    for source, destination in (
        ("openapi/openApi.yaml", "assets/openapi.yaml"),
        ("postman/ITMO-ACS.postman_collection.json", "assets/ITMO-ACS.postman_collection.json"),
    ):
        files.append(File.generated(config, destination, content=(root / source).read_bytes()))
    return files
