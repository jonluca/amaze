#!/usr/bin/env python3
"""Reproduce the reviewed HiGHS source subset without build-time downloads."""

import argparse
import hashlib
import json
import re
import shutil
import subprocess
import tarfile
import tempfile
import urllib.request
from pathlib import Path

VERSION = "1.15.1"
COMMIT = "04024d701f79feb8e2f18bc3df0dffc04ef05088"
ARCHIVE_SHA256 = "2e121a70ae00f56db8e5ed993e4046c247248fa6280d839ff4808fa958971f0d"
URL = f"https://codeload.github.com/ERGO-Code/HiGHS/tar.gz/{COMMIT}"
PACKAGE = Path(__file__).resolve().parents[1]
PATCHES = (
    ("3177.patch", "664ed8898303f54614ab4f919d6b73b6d9099cd369f7f0665f0d7e1865393f68"),
    ("3179.patch", "d51fa825370fb1e785b3083cc61816eea6b0698f701989aa43efe7ec46c9411a"),
    ("3181.patch", "2d3fde7ca6da73a92b4bddd27c31e2f1239b41b0f9aa3107fb1f16a36e81ebe6"),
)
SOURCE_GROUPS = (
    "highs_sources", "cupdlp_sources", "ipx_sources", "basiclu_sources",
    "hipo_sources", "factor_highs_sources", "hipo_util_sources",
)


LICENSES = {
    "LICENSE.txt": "HiGHS-MIT.txt",
    "extern/pdqsort/license.txt": "pdqsort-Zlib.txt",
    "extern/amd/License.txt": "AMD-BSD-3-Clause.txt",
    "extern/metis/LICENSE.txt": "METIS-Apache-2.0.txt",
    "extern/rcm/LICENSE": "RCM-MIT.txt",
}


def copy(source, destination):
    destination.parent.mkdir(parents=True, exist_ok=True)
    shutil.copyfile(source, destination)


def file_manifest(root):
    return {str(path.relative_to(root)): hashlib.sha256(path.read_bytes()).hexdigest()
            for path in root.rglob("*") if path.is_file()}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Use a previously downloaded archive")
    parser.add_argument("--check", action="store_true", help="Verify the checked-in subset matches the pin")
    args = parser.parse_args()

    with tempfile.TemporaryDirectory(prefix="prism-highs-") as temporary:
        workspace = Path(temporary)
        archive = args.archive or workspace / "source.tar.gz"
        if args.archive is None:
            urllib.request.urlretrieve(URL, archive)
        actual = hashlib.sha256(archive.read_bytes()).hexdigest()
        if actual != ARCHIVE_SHA256:
            raise SystemExit(f"HiGHS archive SHA256 mismatch: {actual}")
        with tarfile.open(archive) as source_archive:
            source_archive.extractall(workspace, filter="data")
        upstream = workspace / f"HiGHS-{COMMIT}"
        # Backport only the reviewed and merged upstream correctness fixes.
        # Each patch contains unchanged highs/ hunks from the linked PR diff.
        for name, expected in PATCHES:
            patch = PACKAGE / "Patches" / name
            if hashlib.sha256(patch.read_bytes()).hexdigest() != expected:
                raise SystemExit(f"Upstream fix checksum mismatch: {name}")
            subprocess.run(["git", "apply", "--check", str(patch)], cwd=upstream, check=True)
            subprocess.run(["git", "apply", str(patch)], cwd=upstream, check=True)
        result = workspace / "CHighs"
        include = result / "include"
        include.mkdir(parents=True)

        source_lists = (upstream / "cmake/sources.cmake").read_text()
        source_paths = []
        for group in SOURCE_GROUPS:
            match = re.search(r"set\(" + group + r"\s+([^)]*)\)", source_lists)
            if match is None:
                raise SystemExit(f"Missing upstream source list {group}")
            source_paths.extend("highs/" + name for name in match[1].split())
        source_paths.extend(("extern/HighsExtrasApi.cpp", "extern/HighsExtrasExternalDeps.cpp"))

        # Keep relative paths and bytes after the three declared upstream fixes.
        for relative in sorted(set(source_paths)):
            copy(upstream / relative, result / "src" / relative)
        for source in (upstream / "highs").rglob("*"):
            if source.suffix not in {".h", ".hpp", ".hh"}:
                continue
            # Keep local includes beside sources as several components have
            # different headers named Model.h or Control.h.
            relative = source.relative_to(upstream / "highs")
            copy(source, include / relative)
            copy(source, result / "src/highs" / relative)
        # Extras dispatch needs declarations only. Both pdqsort include
        # spellings occur upstream, one relative to the main include root.
        for name in ("HighsExtrasApi.h", "HighsExtrasApiBinding.h", "HighsExtrasExternalDeps.h", "OrderingPrint.h",
                     "amd/amd.h", "amd/SuiteSparse_config.h", "blas/mycblas.h", "metis/metis.h", "rcm/rcm.h",
                     "pdqsort/pdqsort.h"):
            copy(upstream / "extern" / name, include / name)
        copy(upstream / "extern/pdqsort/pdqsort.h", result / "extern/pdqsort/pdqsort.h")

        # The optional HiPO external providers, compressed file reader, GPU, and
        # dynamic extras loading are absent. Internal HiPO wrappers remain in the
        # MIT core, exactly as in the upstream MIT static library configuration.
        (include / "HConfig.h").write_text(f'''// Generated by scripts/vendor_highs.py; Apple static, MIT configuration.
#ifndef HCONFIG_H_
#define HCONFIG_H_
#define FAST_BUILD
#define CUPDLP_CPU
#define HIGHS_NO_DEFAULT_THREADS
#define HIGHS_HAVE_BUILTIN_CLZ
#define HIGHS_GITHASH "{COMMIT}+upstream-3177-3179-3181"
#define HIGHS_VERSION_MAJOR 1
#define HIGHS_VERSION_MINOR 15
#define HIGHS_VERSION_PATCH 1
#endif
''')
        (include / "module.modulemap").write_text('''module CHighs {
    header "interfaces/highs_c_api.h"
    export *
}
''')
        manifest = file_manifest(result)
        manifest_path = PACKAGE / "VendorManifest.json"
        destination = PACKAGE / "Sources/CHighs"
        licenses = PACKAGE / "Licenses"
        if args.check:
            if file_manifest(destination) != manifest or json.loads(manifest_path.read_text()) != manifest:
                raise SystemExit("Vendored HiGHS differs from the pinned reproducible subset")
            for source, name in LICENSES.items():
                if (licenses / name).read_bytes() != (upstream / source).read_bytes():
                    raise SystemExit(f"Vendored license differs from the pin: {name}")
            print(f"Verified {len(manifest)} vendored files against HiGHS {VERSION} {COMMIT}")
            return
        if destination.exists():
            shutil.rmtree(destination)
        destination.parent.mkdir(parents=True, exist_ok=True)
        shutil.copytree(result, destination)
        manifest_path.write_text(json.dumps(manifest, indent=2, sort_keys=True) + "\n")
        for source, name in LICENSES.items():
            copy(upstream / source, licenses / name)
        print(f"Vendored {len(manifest)} files from HiGHS {VERSION} {COMMIT}")


if __name__ == "__main__":
    main()
