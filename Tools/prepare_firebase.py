#!/usr/bin/env python3
"""隔離試験済みの Firebase 11.9.0 ソース依存を通常版向けに準備する。

初回は python3 Tools/prepare_firebase.py で LocalPackages/ に9パッケージを作る。
--cache-dir DIR は固定コミットの公開アーカイブの読み取り・保管先。編成済みの
LocalPackages/ は内容を照合して再利用する。不一致の既存物は修復・上書きしない。
--verify-only は展開済みの全内容を無通信・読み取り専用で照合する。
併せて --cache-dir DIR を指定した場合は公開アーカイブ11件も照合する。
Firestore の証明書一覧だけは、公式の修正版 12.19.3 から差し替える（replace_root_certificates）。
GitHub が圧縮形式を変更すると取得物の照合は失敗する。更新時は取得物・展開後の
パッケージを隔離環境で確認し、試験済みの内容でロックを更新する。
"""

import argparse
import base64
from contextlib import contextmanager
import fcntl
import hashlib
import http.client
import json
import os
from pathlib import Path
import re
import shutil
import stat
import sys
import tarfile
import tempfile


LOCK_FILE = Path(__file__).resolve().with_name("firebase-source-lock.json")
SHIM = "strings/internal/has_absl_stringify.h"
UPSTREAM = "abseil-cpp"
WRAPPER = "abseil-cpp-SwiftPM"
CHUNK_SIZE = 1024 * 1024
PEM = re.compile(rb"-----BEGIN CERTIFICATE-----([A-Za-z0-9+/=\s]+)-----END CERTIFICATE-----")


def require(condition, message):
    if not condition:
        raise ValueError(message)


def ensure_directory(path, *, create=False):
    for directory in (*reversed(path.parents), path):
        if create and not os.path.lexists(directory):
            directory.mkdir(exist_ok=True)
        require(stat.S_ISDIR(directory.lstat().st_mode), f"実ディレクトリが必要です: {directory}")


@contextmanager
def open_regular(path):
    fd = os.open(path, os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK)
    try:
        require(stat.S_ISREG(os.fstat(fd).st_mode), f"通常ファイルが必要です: {path}")
        with os.fdopen(fd, "rb", closefd=False) as stream:
            yield stream
    finally:
        os.close(fd)


def file_digest(stream):
    digest = hashlib.sha256()
    for block in iter(lambda: stream.read(CHUNK_SIZE), b""):
        digest.update(block)
    return digest.hexdigest()


def validate_link(path, package):
    target = os.readlink(path)
    require(not os.path.isabs(target) and path.resolve().is_relative_to(package),
            f"パッケージ外へのリンク: {path}")
    require(path.exists(), f"リンク先が存在しません: {path}")
    return target


def tree_digest(package):
    """Hash entry type, relative path and payload in sorted directory traversal order."""
    digest = hashlib.sha256()

    def visit(directory):
        for path in sorted(directory.iterdir(), key=lambda entry: entry.name):
            info = path.lstat()
            relative = path.relative_to(package).as_posix()
            if stat.S_ISDIR(info.st_mode):
                entry = [relative, "dir"]
            elif stat.S_ISLNK(info.st_mode):
                entry = [relative, "link", validate_link(path, package)]
            else:
                require(stat.S_ISREG(info.st_mode) and info.st_nlink == 1,
                        f"通常ファイルまたは内部シンボリックリンクが必要です: {path}")
                with open_regular(path) as stream:
                    entry = [relative, "file", bool(info.st_mode & 0o111), file_digest(stream)]
            digest.update(json.dumps(entry, separators=(",", ":")).encode("ascii") + b"\n")
            if stat.S_ISDIR(info.st_mode):
                visit(path)

    visit(package)
    return digest.hexdigest()


def verify_packages(directory, packages):
    require({p.name for p in directory.iterdir()} == packages.keys(),
            "LocalPackages の構成が固定された9パッケージと一致しません")
    for name, expected in packages.items():
        package = directory / name
        require(stat.S_ISDIR(package.lstat().st_mode), f"実パッケージディレクトリが必要です: {name}")
        manifest = package / "Package.swift"
        with open_regular(manifest) as stream:
            require(file_digest(stream) == expected["manifest_sha256"], f"Package.swift が不一致: {name}")
        require(tree_digest(package) == expected["tree_sha256"], f"パッケージ内容が不一致: {name}")


def archive_path(cache, name, source):
    return cache / f"{name.lower()}-{source['commit']}.tar.gz"


def verify_archive(stream, filename, source):
    require(os.fstat(stream.fileno()).st_size == source["bytes"]
            and file_digest(stream) == source["sha256"], f"公開アーカイブが不一致: {filename}")
    stream.seek(0)


def download_archive(path, source):
    # 固定の公開ホストにGETのみ。リダイレクト、認証、プロキシ設定は使用しない。
    with tempfile.TemporaryDirectory(prefix=".firebase-download-", dir=path.parent) as directory:
        scratch = Path(directory) / path.name
        connection = http.client.HTTPSConnection("codeload.github.com", timeout=90)
        try:
            connection.request("GET", f"/{source['repo']}/tar.gz/{source['commit']}")
            with connection.getresponse() as response, scratch.open("x+b") as stream:
                require(response.status == 200, f"公開アーカイブの取得に失敗: {path.name} (HTTP {response.status})")
                remaining = source["bytes"]
                while remaining:
                    block = response.read(min(remaining, CHUNK_SIZE))
                    require(block, f"公開アーカイブが途中で終了: {path.name}")
                    stream.write(block)
                    remaining -= len(block)
                require(not response.read(1), f"公開アーカイブのサイズ超過: {path.name}")
                stream.flush()
                stream.seek(0)
                verify_archive(stream, path.name, source)
        finally:
            connection.close()
        try:
            os.link(scratch, path)
        except FileExistsError:
            pass  # 別プロセスが先に保管した場合も呼び出し元で照合する。


def extract_archive(stream, destination, source):
    archive_root = source["repo"].split("/")[1] + "-" + source["commit"]
    destination.mkdir()
    links = []
    seen = set()
    with tarfile.open(fileobj=stream, mode="r:gz") as archive:
        for member in archive:
            root, *parts = member.name.split("/")
            require(root == archive_root and all(part not in {"", ".", ".."} for part in parts),
                    f"公開アーカイブ内のパスが不正: {member.name}")
            require(member.name not in seen, f"公開アーカイブ内のパスが重複: {member.name}")
            seen.add(member.name)
            path = destination.joinpath(*parts)
            if member.isdir():
                path.mkdir(parents=True, exist_ok=True)
                continue
            require(parts and (member.isfile() or member.issym()), f"未対応のアーカイブ項目: {member.name}")
            path.parent.mkdir(parents=True, exist_ok=True)
            if member.issym():
                links.append((path, member.linkname))
                continue
            with archive.extractfile(member) as payload, path.open("xb") as out:
                shutil.copyfileobj(payload, out)
            path.chmod(0o755 if member.mode & 0o111 else 0o644)
    # ファイルの書き込みが終わってからリンクを作り、リンク経由の展開を防ぐ。
    for path, target in links:
        path.symlink_to(target)
    for path, _ in links:
        validate_link(path, destination)


def certificate_digests(data):
    """PEM の証明書ごとに、DER の SHA-256 を返す。"""
    return [hashlib.sha256(base64.b64decode(b"".join(body.split()), validate=True)).hexdigest()
            for body in PEM.findall(data)]


def replace_root_certificates(tree, workspace, roots):
    """Firestore の証明書一覧を公式の修正版に替え、指定した証明書を除く。

    11.9.0 の一覧は、2026年10月に鍵の漏えいが公表された eMudhra の中間認証局につながる。
    https://firebase.google.com/support/guides/compromised-emudhra-intermediate-ca
    """
    source = (workspace / roots["source"] / roots["path"]).read_text(encoding="ascii")
    parts = re.fullmatch(r"(.*_generated_data\[\] = \{\n)((?: +(?:0x[0-9a-f]{2},? ?)+\n)+)( +0x00  //.*)", source, re.DOTALL)
    require(parts, "証明書一覧の形式が不一致")
    data = bytes.fromhex("".join(re.findall(r"0x([0-9a-f]{2})", parts[2])))
    for digest in roots["removed_sha256"]:
        # 各項目は「# <DER の SHA-256>」の行で始まり、PEM の終わりと空行で終わる。
        entry = re.compile(b"# " + digest.encode("ascii") + rb"\n.*?-----END CERTIFICATE-----\n\n", re.DOTALL)
        data, removed = entry.subn(b"", data)
        require(removed == 1, f"除く証明書が一意に見つかりません: {digest}")
    digests = certificate_digests(data)
    require(len(digests) == len(set(digests)) == roots["count"], "証明書の件数が不一致")
    require(not set(digests) & set(roots["denied_sha256"]), "除くべき証明書が残っています")
    lines = (data[start:start + 12] for start in range(0, len(data), 12))
    body = "".join("    " + " ".join(f"0x{byte:02x}," for byte in line) + "\n" for line in lines)
    (tree / "firebase-ios-sdk" / roots["path"]).write_text(parts[1] + body + parts[3], encoding="ascii")


def prepare_sources(tree, workspace, cache, lock):
    for name, source in lock["sources"].items():
        path = archive_path(cache, name, source)
        if not os.path.lexists(path):
            download_archive(path, source)
        destination = (tree if name in lock["packages"] else workspace) / name
        with open_regular(path) as stream:
            verify_archive(stream, path.name, source)
            extract_archive(stream, destination, source)

    # SwiftPM 用の定義・申告・互換ヘッダーを保持し、指定されたソースだけを上流から採る。
    absl = tree / WRAPPER / "absl"
    files = [path for path in absl.rglob("*") if path.is_file() and path.relative_to(absl).as_posix() != SHIM]
    require(len(files) == lock["abseil_upstream_files"], "Abseil 上流ファイル数が不一致")
    for path in files:
        upstream = workspace / UPSTREAM / "absl" / path.relative_to(absl)
        shutil.copyfile(upstream, path)

    replace_root_certificates(tree, workspace, lock["root_certificates"])

    for name, overlay in lock["manifest_overlays"].items():
        path = tree / name / "Package.swift"
        manifest = path.read_bytes()
        if name == "firebase-ios-sdk":
            setting = b'ProcessInfo.processInfo.environment["FIREBASE_SOURCE_FIRESTORE"] != nil'
            require(manifest.count(setting) == 4, "Firestore ソース切替の位置が不一致")
            manifest = manifest.replace(setting, b"true")
        path.write_bytes(manifest + overlay.encode("utf-8"))


def run(output, cache, verify_only, lock):
    ensure_directory(output, create=not verify_only)
    if cache is not None:
        require(not any(path.exists() and path.samefile(output) for path in (cache, *cache.parents)),
                "キャッシュは LocalPackages の外に置いてください")
    fd = os.open(output, os.O_DIRECTORY | os.O_NOFOLLOW | os.O_RDONLY)
    try:
        fcntl.flock(fd, fcntl.LOCK_SH if verify_only else fcntl.LOCK_EX)
        if verify_only or any(output.iterdir()):
            verify_packages(output, lock["packages"])
            verified_archives = 0
            if cache is not None:
                ensure_directory(cache)
                for name, source in lock["sources"].items():
                    path = archive_path(cache, name, source)
                    if verify_only or os.path.lexists(path):
                        with open_regular(path) as stream:
                            verify_archive(stream, path.name, source)
                        verified_archives += 1
            print(f"PASS: LocalPackages の9パッケージ、公開アーカイブ{verified_archives}件を照合しました")
            return

        with tempfile.TemporaryDirectory(prefix=".prepare-firebase-", dir=output) as temporary:
            workspace = Path(temporary)
            tree = workspace / "packages"
            tree.mkdir()
            archives = cache if cache is not None else workspace / "archives"
            ensure_directory(archives, create=True)
            prepare_sources(tree, workspace, archives, lock)
            verify_packages(tree, lock["packages"])
            require(set(output.iterdir()) == {workspace}, "生成中に LocalPackages の内容が変更されました")
            packages = sorted(tree.iterdir())
            try:
                for package in packages:
                    package.rename(output / package.name)
            except BaseException:
                for package in reversed(packages):
                    if not os.path.lexists(package):
                        (output / package.name).rename(package)
                raise
        print(f"PASS: 公開アーカイブ{len(lock['sources'])}件を照合し、LocalPackages に9パッケージを生成しました")
    finally:
        os.close(fd)


def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--cache-dir", type=Path, help="公開アーカイブの読み取り・保管先")
    parser.add_argument("--verify-only", action="store_true", help="無通信・読み取り専用で照合")
    args = parser.parse_args()
    output = LOCK_FILE.parent.parent / "LocalPackages"
    cache = Path(os.path.abspath(args.cache_dir.expanduser())) if args.cache_dir is not None else None
    try:
        with open_regular(LOCK_FILE) as stream:
            lock = json.load(stream)
        require(lock["format"] == 1, "ロックファイルの形式が未対応")
        run(output, cache, args.verify_only, lock)
    except (OSError, ValueError, RuntimeError, tarfile.TarError, http.client.HTTPException) as error:
        parser.exit(1, f"ERROR: {error}\n")


if __name__ == "__main__":
    main()
