"""Native iOS has no tar/gzip binaries. These commands run inside the embedded
CPython 3.13 interpreter, so `tar czf`, `tar xzf`, `gzip` and `gunzip` produce
real RFC 1952 / ustar archives without spawning an ELF process."""

import gzip
import os
import shutil
import sys
import tarfile


def fail(message):
    print(message, file=sys.stderr)
    return 1


def resolve_in_cwd(path):
    root = os.path.realpath(os.getcwd())
    target = os.path.realpath(path)
    if target != root and not target.startswith(root + os.sep):
        raise ValueError("path escapes the workspace: " + path)
    return target


def parse_tar_args(args):
    if not args:
        raise ValueError("usage: tar czf <archive.tar.gz> <paths...> | tar xzf <archive> [-C dir] | tar tzf <archive>")
    flag = args[0]
    if not flag.startswith("-") and len(flag) >= 2 and flag[0] in "cxt":
        flag = "-" + flag
    if not flag.startswith("-"):
        raise ValueError("tar: first argument must be a mode like czf, xzf or tzf")
    letters = flag[1:]
    mode = next((letter for letter in letters if letter in "cxt"), "")
    if not mode:
        raise ValueError("tar: specify one of c (create), x (extract), t (list)")
    use_gzip = "z" in letters
    verbose = "v" in letters
    if "f" not in letters:
        raise ValueError("tar: this build requires an archive file (-f)")
    rest = args[1:]
    if not rest:
        raise ValueError("tar: missing archive name")
    archive = rest[0]
    return mode, use_gzip, verbose, archive, rest[1:]


def tar_command(args):
    mode, use_gzip, verbose, archive, rest = parse_tar_args(args)
    archive_path = resolve_in_cwd(archive)
    if mode == "c":
        if not rest:
            raise ValueError("tar: nothing to archive")
        members = [resolve_in_cwd(item) for item in rest]
        root = os.path.realpath(os.getcwd())
        with tarfile.open(archive_path, "w:gz" if use_gzip else "w") as bundle:
            for member in members:
                arcname = os.path.relpath(member, root)
                bundle.add(member, arcname=arcname, recursive=True)
                if verbose:
                    print(arcname)
        return 0

    if not os.path.isfile(archive_path):
        raise ValueError("tar: archive not found: " + archive)

    if mode == "t":
        with tarfile.open(archive_path, "r:gz" if use_gzip else "r:*") as bundle:
            for member in bundle.getmembers():
                print(member.name)
        return 0

    destination = os.getcwd()
    if rest:
        if rest[0] == "-C" and len(rest) >= 2:
            destination = resolve_in_cwd(rest[1])
        else:
            raise ValueError("tar: only -C <dir> is supported when extracting")
    root = os.path.realpath(destination)
    with tarfile.open(archive_path, "r:gz" if use_gzip else "r:*") as bundle:
        members = []
        for member in bundle.getmembers():
            target = os.path.realpath(os.path.join(root, member.name))
            if target != root and not target.startswith(root + os.sep):
                raise ValueError("tar: refusing to extract outside the workspace: " + member.name)
            if member.issym() or member.islnk():
                # Symlinks can escape the sandbox even when the member path is
                # relative; drop them instead of creating a link.
                continue
            members.append(member)
        bundle.extractall(root, members=members, filter='data')
        if verbose:
            for member in members:
                print(member.name)
    return 0


def gzip_command(args, decompress):
    if not args:
        return fail("usage: " + ("gunzip" if decompress else "gzip") + " <file...>")
    for name in args:
        source = resolve_in_cwd(name)
        if decompress:
            if not source.endswith(".gz"):
                return fail("gunzip: not a .gz file: " + name)
            target = source[:-3]
            with gzip.open(source, "rb") as reader, open(target, "wb") as writer:
                shutil.copyfileobj(reader, writer)
            os.remove(source)
        else:
            target = source + ".gz"
            with open(source, "rb") as reader, gzip.open(target, "wb") as writer:
                shutil.copyfileobj(reader, writer)
            os.remove(source)
    return 0


def main(argv):
    if len(argv) < 2:
        return fail("usage: agentdeck_shell <tar|gzip|gunzip> ...")
    tool, args = argv[1], argv[2:]
    try:
        if tool == "tar":
            return tar_command(args)
        if tool == "gzip":
            return gzip_command(args, decompress=False)
        if tool == "gunzip":
            return gzip_command(args, decompress=True)
        return fail("unknown tool: " + tool)
    except (OSError, ValueError, tarfile.TarError) as error:
        return fail(tool + ": " + str(error))


if __name__ == "__main__":
    sys.exit(main(sys.argv))
