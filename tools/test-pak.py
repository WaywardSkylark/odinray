# SPDX-License-Identifier: GPL-2.0-or-later
"""Run with python3 tools/test-pak.py ./odinray."""
import io
import json
import os
from pathlib import Path
from subprocess import run
import sys
from tempfile import TemporaryDirectory
import zipfile

exe = Path(sys.argv[1]).resolve()


def cli(*args, status=0):
    result = run([exe, "pak", *args], capture_output=True)
    assert result.returncode == status, (args, result.returncode, result.stderr, result.stdout)
    return result.stdout


with TemporaryDirectory() as tmp:
    base = Path(tmp)
    home = base / "home"
    home.mkdir()
    os.environ.update(HOME=str(home), XDG_CONFIG_HOME=str(home), SDL_VIDEODRIVER="unavailable")
    help_text = cli()
    assert help_text == cli("help") == cli("--help")
    assert b"odinray pak list" in help_text
    cli(base, status=2)
    source = base / "tree"
    folder = source / "nested"
    folder.mkdir(parents=True)
    (folder / "big").write_bytes(b"sample" * 4000)
    (folder / "empty").write_bytes(b"")
    (source / "tiny").write_bytes(b"x")
    cli("pack", status=2)
    cli("check", source, "--force", status=2)
    for fmt in ("pk3", "pak"):
        out = base / ("test." + fmt)
        cli("pack", out, source)
        cli("pack", out, source, status=1)
        report = json.loads(cli("list", out, "--json"))
        assert json.loads(cli("--json", "list", out)) == report
        assert report["format"] == fmt.upper()
        assert len(report["members"]) == 3
        assert json.loads(cli("check", "--json", out))["ok"]
        if fmt == "pk3":
            run(["unzip", "-t", out], check=True)
            with zipfile.ZipFile(out) as z:
                assert z.testzip() is None
                assert z.getinfo("nested/big").compress_type == zipfile.ZIP_DEFLATED
                assert z.getinfo("tiny").compress_type == zipfile.ZIP_STORED
                assert z.read("nested/big") == (folder / "big").read_bytes()
        dest = base / fmt
        cli("extract", out, dest)
        cli("extract", out, dest, status=1)
        cli("extract", out, dest, "--force")
        assert (dest / "nested/big").read_bytes() == (folder / "big").read_bytes()
        cli("add", out, "fresh", source / "tiny")
        cli("rename", out, "fresh", "renamed")
        cli("remove", out, "tiny")
        cli("replace", out, "renamed", folder / "big")
        cli("check", out)
        cli("extract", out, dest, "RENAMED")
        assert (dest / "renamed").read_bytes() == (folder / "big").read_bytes()
        if fmt == "pk3":
            run(["unzip", "-t", out], check=True)
    cli("compare", base / "test.pak", base / "test.pk3")
    long_names = base / "names.pk3"
    with zipfile.ZipFile(long_names, "w") as z:
        z.writestr("a" * 63, b"")
        z.writestr("b" * 64, b"")
    warnings = json.loads(cli("check", long_names, "--json"))
    assert warnings["ok"] and not warnings["members"][0]["warning"]
    assert warnings["members"][1]["warning"]
    assert cli("check", long_names).count(b"warning") == 1
    outside = base / "outside"
    outside.mkdir()
    sentinel = outside / "big"
    sentinel.write_bytes(b"unchanged")
    dest = base / "links"
    dest.mkdir()
    linked = dest / "nested"
    if os.name != "nt":
        chosen = base / "chosen"
        actual = base / "actual"
        actual.mkdir()
        chosen.symlink_to(actual, target_is_directory=True)
        mask = os.umask(0o027)
        try:
            cli("extract", out, chosen)
            cli("extract", out, chosen / "sub")
        finally:
            os.umask(mask)
        for target in (actual, actual / "sub"):
            assert (target / "nested").stat().st_mode & 0o777 == 0o750
            assert (target / "nested/big").stat().st_mode & 0o777 == 0o640
        linked.symlink_to(outside, target_is_directory=True)
        cli("extract", out, dest, "--force", status=1)
        assert list(outside.iterdir()) == [sentinel]
        linked.unlink()
        linked.mkdir()
        (linked / "big").symlink_to(sentinel)
        cli("extract", out, dest, "--force", status=1)
        (linked / "big").unlink()
    else:
        linked.mkdir()
    os.link(sentinel, linked / "big")
    cli("extract", out, dest, "--force")
    assert sentinel.read_bytes() == b"unchanged"
    # An independently compressed member with a data descriptor and ZIP stub.
    class Stream(io.BytesIO):
        def seek(self, *args):
            raise io.UnsupportedOperation()

    stream = Stream()
    payload = bytes(range(256)) * 100
    with zipfile.ZipFile(stream, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=1) as z:
        z.writestr("z", payload)
        z.writestr("a", b"")
    custom = base / "foreign.zip"
    custom.write_bytes(b"stub" + stream.getvalue())
    cli("check", custom)

    def packed(path, member):
        with zipfile.ZipFile(path) as z:
            assert z.read(member) == payload
            info = z.getinfo(member)
            start = info.header_offset + 30 + len(member)
            return path.read_bytes()[start:start + info.compress_size]

    original = packed(custom, "z")
    cli("rename", custom, "z", "zed")
    assert packed(custom, "zed") == original
    with zipfile.ZipFile(custom) as z:
        assert z.namelist() == ["zed", "a"]

    bad = base / "bad"
    with zipfile.ZipFile(bad, "w") as z:
        z.writestr("../escape", b"bad")
        z.writestr("x", b"one")
        z.writestr("X", b"two")
        z.writestr("unsupported", b"data", compress_type=zipfile.ZIP_BZIP2)
    single = base / "single"
    cli("extract", bad, single, "../escape", status=1)
    assert not single.exists()
    partial = run([exe, "pak", "extract", bad, dest, "--force"], capture_output=True)
    assert partial.returncode == 1 and partial.stderr.count(b"skipped ") == 2
    assert b"../escape" in partial.stderr and b"unsupported" in partial.stderr
    assert (dest / "X").read_bytes() == b"two"
    assert not (base / "escape").exists()
    rows = json.loads(cli("list", bad, "--json"))["members"]
    assert rows[0]["entry"]["unsafe"] and rows[1]["entry"]["duplicate"]
    assert rows[3]["entry"]["unsupported"]
    cli("extract", bad, dest, "x", "--force")
    assert (dest / "X").read_bytes() == b"two"
    bad.write_bytes(bad.read_bytes().replace(b"one", b"xxx").replace(b"two", b"yyy"))
    result = json.loads(cli("check", bad, "--json", status=1))
    assert [r["error"] for r in result["members"]].count("CRC mismatch") == 2
    # A damaged directory still exposes later records with known boundaries.
    broken = bytearray(bad.read_bytes())
    at = broken.index(b"PK\x01\x02")
    for i in range(4):
        if i < 2:
            broken[at + 8] |= 1
        elif i == 3:
            broken[at] = 0
        at += 46 + int.from_bytes(broken[at + 28:at + 30], "little")
    bad.write_bytes(broken)
    result = json.loads(cli("check", bad, "--json", status=1))
    assert result["error"] and len(result["members"]) == 3
    assert [r["error"] for r in result["members"]] == ["encrypted member"] * 2 + ["CRC mismatch"]
    cli("remove", bad, "X", status=1)
    assert bad.read_bytes() == broken
    bad.write_bytes(b"broken")
    assert json.loads(cli("list", bad, "--json", status=1))["error"]

    # What needs what. The lower package's shader counts, the higher one's file does.
    game = base / "game"
    game.mkdir()
    with zipfile.ZipFile(game / "pak0.pk3", "w") as z:
        z.writestr("scripts/low.shader", "wall/a\n{\n{\nmap wall/low.tga\n}\n}\n")
        z.writestr("wall/low.jpg", b"old")
    new = base / "new.pk3"
    with zipfile.ZipFile(new, "w") as z:
        z.writestr("scripts/new.shader", "wall/a\n{\n{\nmap wall/new.tga\n}\n}\nwall/b\n{\n{\nmap wall/gone.tga\n}\n}\n")
        z.writestr("WALL/low.jpg", b"new")
    report = json.loads(cli("needs", game, new, "--from", "wall/a", "--json"))
    assert report["ok"] and report["packages"] == ["pak0.pk3", "new.pk3"] and not report["loose"]
    found = {f["path"]: f["package"] for f in report["files"]}
    assert found == {"scripts/low.shader": 0, "wall/low.jpg": 1}
    step = report["links"][next(f for f in report["files"] if f["kind"] == "picture")["why"]]
    assert step["how"] == "stage" and report["files"][step["from"]]["start"]
    text = cli("needs", game, new, "--from", "wall/b", status=1)
    assert b"missing picture wall/gone.tga" in text and b"shader wall/b, stage" in text
    # From a whole package: a shader nobody uses may name what was never shipped.
    assert b"1 absent" in cli("needs", game, new, "--from", "new.pk3")
    cli("needs", game, new)
    hides = json.loads(cli("hidden", game, new, "--json"))["hidden"]
    assert [(h["kind"], h["name"], h["winner"]["package"]) for h in hides] == [("shader", "wall/a", 0), ("file", "wall/low.jpg", 1)]
    assert b"the LOWER package wins" in cli("hidden", game, new)
    assert b"LOWER" not in cli("hidden", new)
    (game / "wall").mkdir()
    assert b"Only packages are read." in cli("needs", game)
    cli("needs", game, "--from", "wall/none", status=1)
    cli("needs", base / "none.pk3", status=1)
    cli("needs", dest, status=1)
    for wrong in (["needs"], ["hidden"], ["needs", game, "--from"], ["hidden", game, "--from", "wall/a"], ["needs", game, "--what"]):
        cli(*wrong, status=2)
    assert not list(home.iterdir()), "pak commands must leave settings alone"
    print("Command checks passed")
