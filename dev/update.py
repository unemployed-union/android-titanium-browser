#!/usr/bin/env python3
"""Inspect upstream metadata and prepare isolated Titanium update worktrees."""

import argparse
import base64
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
from urllib.error import URLError
from urllib.parse import quote
from urllib.request import Request, urlopen
from xml.etree import ElementTree

ROOT = Path(__file__).resolve().parents[1]
BROWSER = "jqssun/android-titanium-browser"
EXTENSION = "jqssun/android-titanium-extension"
VANADIUM = "https://github.com/GrapheneOS/Vanadium.git"
CHROMIUM = "https://chromium.googlesource.com/chromium/src"
SHA = r"[0-9a-f]{40}"
DIGEST = r"[0-9a-f]{64}"
VERSION = r"\d+\.\d+\.\d+\.\d+"
PIN_KEYS = (
    "CHROMIUM_VERSION", "CHROMIUM_COMMIT", "VANADIUM_TAG", "VANADIUM_COMMIT",
    "DEPOT_TOOLS_COMMIT", "EXTENSION_URL", "EXTENSION_SHA256",
)
STAGES = {
    "v8": ("subprojects", 0),
    "third_party/search_engines_data/resources": ("subprojects", 1),
    "third_party/devtools-frontend/src": ("titanium", 1),
}


class UpdateError(Exception):
    pass


def require(condition, message):
    if not condition:
        raise UpdateError(message)


def command(*args, cwd=None, env=None):
    result = subprocess.run(args, cwd=cwd or ROOT, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.PIPE, env=env)
    if result.returncode:
        raise UpdateError(result.stderr.strip() or result.stdout.strip()
                          or f"{args[0]} {args[1]} failed ({result.returncode})")
    return result.stdout.rstrip("\n")


def git(*args, cwd=None):
    return command("git", "-c", "core.hooksPath=/dev/null", "-c", "core.fsmonitor=false",
                   "-c", "submodule.recurse=false", "-c", "rerere.enabled=false",
                   "-c", "commit.gpgsign=false", *args, cwd=cwd,
                   env={**os.environ, "GIT_TERMINAL_PROMPT": "0", "GIT_NO_LAZY_FETCH": "1"})


def get(url, limit=8 * 1024 * 1024):
    request = Request(url, headers={"User-Agent": "YeongduBrowser-update"})
    with urlopen(request, timeout=30) as response:
        data = response.read(limit + 1)
    require(len(data) <= limit, f"Metadata or asset exceeds size limit: {url}")
    return data


def release(repo):
    info = json.loads(get(f"https://api.github.com/repos/{repo}/releases/latest"))
    require(not info["draft"] and not info["prerelease"], f"No stable release for {repo}")
    return info


def resolve_tag(url, tag):
    ref = f"refs/tags/{tag}"
    matches = {line.split()[1]: line.split()[0]
               for line in git("ls-remote", "--exit-code", url, ref, ref + "^{}").splitlines()}
    return matches[ref + "^{}"] if ref + "^{}" in matches else matches[ref]


def pinned(text):
    result = {"TITANIUM_COMMIT": find(r"^# Titanium (" + SHA + r")$", text, "Titanium pin")}
    for key in PIN_KEYS:
        result[key] = find(rf"^{key}=([^\s]+)$", text, key)
    return result


def find(pattern, text, label):
    matches = re.findall(pattern, text, re.M)
    require(len(matches) == 1, f"Expected one {label}; review the upstream recipe")
    return matches[0]


def extension_pin(gclient):
    tag = find(
        r"https://github\.com/jqssun/android-titanium-extension/releases/"
        r"(?:(latest)/download|download/([A-Za-z0-9._-]+))/titanium\.crx", gclient,
        "Titanium CRX URL",
    )
    latest, fixed_tag = tag
    if latest:
        info = release(EXTENSION)
    else:
        info = json.loads(get(f"https://api.github.com/repos/{EXTENSION}/releases/tags/"
                              f"{quote(fixed_tag, safe='')}"))
    require(not info["draft"] and not info["prerelease"], "Candidate CRX release is unstable")
    release_tag = info["tag_name"]
    require(re.fullmatch(r"[A-Za-z0-9._-]+", release_tag), "Unexpected CRX release tag")
    url = f"https://github.com/{EXTENSION}/releases/download/{release_tag}/titanium.crx"
    assets = [asset for asset in info["assets"] if asset["browser_download_url"] == url]
    require(len(assets) == 1, "Expected one titanium.crx release asset")
    digest = (assets[0].get("digest") or "").removeprefix("sha256:")
    if not re.fullmatch(DIGEST, digest):
        digest = hashlib.sha256(get(url, limit=32 * 1024 * 1024)).hexdigest()
    return url, digest


def candidate_pins(repository, current, commit, deps_details):
    submodule = git("ls-tree", commit, "vanadium", cwd=repository)
    vanadium = find(r"^160000 commit (" + SHA + r")\tvanadium$", submodule, "Vanadium gitlink")
    config = git("show", f"{commit}:.gitmodules", cwd=repository)
    url = find(r"^\s*url\s*=\s*(\S+)$", config, "Vanadium URL")
    require(url == VANADIUM, "Vanadium URL changed; review .gitmodules")
    recipe = git("show", f"{commit}:build.sh", cwd=repository)
    require("git -C vanadium describe --tags" in recipe,
            "Titanium Chromium version selection changed; review build.sh")
    if vanadium == current["VANADIUM_COMMIT"]:
        vanadium_tag = current["VANADIUM_TAG"]
    else:
        tags = {}
        for line in git("ls-remote", "--tags", VANADIUM, "refs/tags/[0-9]*").splitlines():
            oid, ref = line.split()
            tag = ref.removeprefix("refs/tags/")
            if tag.endswith("^{}") or tag not in tags:
                tags[tag.removesuffix("^{}")] = oid
        names = [tag for tag, oid in tags.items()
                 if oid == vanadium and re.fullmatch(VERSION + r"(?:\.\d+)?", tag)]
        require(len(names) == 1, f"Expected one release tag at Vanadium {vanadium}")
        vanadium_tag = names[0]
    version = ".".join(vanadium_tag.split(".")[:4])
    chromium = (current["CHROMIUM_COMMIT"] if version == current["CHROMIUM_VERSION"]
                else resolve_tag(CHROMIUM + ".git", version))
    depot = current["DEPOT_TOOLS_COMMIT"]
    if deps_details or chromium != current["CHROMIUM_COMMIT"]:
        deps = base64.b64decode(get(f"{CHROMIUM}/+/{chromium}/DEPS?format=TEXT")).decode()
        depot = find(r'(?m)^\s*[^\n]*?/chromium/tools/depot_tools\.git[^\n]*?'
                     r'(["\'])(' + SHA + r')\1', deps, "depot_tools pin")[1]
        deps_details.update({
            "DEPS_sha256": hashlib.sha256(deps.encode()).hexdigest(),
            "siso": find(r"'siso_version':\s*'([^']+)'", deps, "Siso pin"),
        })
    extension, digest = extension_pin(git("show", f"{commit}:.gclient", cwd=repository))
    return dict(zip(("TITANIUM_COMMIT", *PIN_KEYS),
                    (commit, version, chromium, vanadium_tag, vanadium, depot, extension, digest)))


def upstream_url():
    if "upstream" in git("remote").splitlines():
        return git("remote", "get-url", "upstream")
    return f"https://github.com/{BROWSER}.git"


def make_plan(repository, reference, details=False):
    current = pinned((ROOT / "dev/versions.env").read_text())
    rel = release(BROWSER)
    tag = rel["tag_name"]
    ref = reference or f"refs/tags/{tag}"
    require(ref == "refs/heads/main" or re.fullmatch(r"refs/tags/[A-Za-z0-9._/-]+", ref),
            "Use --ref main or an exact tag")
    url = upstream_url()
    git("fetch", "--quiet", "--no-tags", "--no-write-fetch-head", url,
        f"{ref}:refs/heads/candidate", cwd=repository)
    target = git("rev-parse", "refs/heads/candidate^{commit}", cwd=repository)
    head = git("rev-parse", "HEAD")
    main = git("ls-remote", "--exit-code", url, "refs/heads/main").split()[0]
    relation = git("rev-list", "--left-right", "--count",
                   f"{current['TITANIUM_COMMIT']}...{target}", cwd=repository).split()
    deps = {"source": f"{CHROMIUM}/+/"} if details else {}
    new = candidate_pins(repository, current, target, deps)
    tags = git("ls-remote", "--refs", "--tags", "--sort=-version:refname", url)
    recent_tags = [line.split()[1].removeprefix("refs/tags/") for line in tags.splitlines()[:5]]
    impacted = git("diff", "--name-status", current["TITANIUM_COMMIT"], target,
                   cwd=repository).splitlines()
    return {
        "base": head, "upstream_main": main, "release": tag, "release_url": rel["html_url"],
        "ref": ref, "recent_tags": recent_tags, "current": current, "candidate": new,
        "candidate_deps": deps,
        "commits_only_in_current": int(relation[0]), "commits_only_in_candidate": int(relation[1]),
        "changes": impacted, "available": new != current and relation[0] == "0",
        "id": f"{target[:12]}-{new['EXTENSION_SHA256'][:12]}",
    }


def print_plan(plan, verbose):
    print(f"Stable release {plan['release']} ({plan['release_url']})")
    print(f"Upstream main {plan['upstream_main']}; selected {plan['ref']}")
    print("Recent Git tags: " + ", ".join(plan["recent_tags"]))
    for name, current in plan["current"].items():
        target = plan["candidate"][name]
        if verbose or target != current or name == "TITANIUM_COMMIT":
            print(f"{name}: {current} -> {target}")
    if plan["commits_only_in_current"]:
        print("Selected ref is behind or diverges from the current pins. Review an explicit tag or main.")
    elif plan["available"]:
        print(f"Update candidate {plan['id']}")
    else:
        print("Selected release and extension match the current pins.")
    if verbose:
        for key, value in plan["candidate_deps"].items():
            print(f"Candidate {key}: {value}")
        for diff in plan["changes"]:
            print(diff)
        if any(".github/workflows/" in change for change in plan["changes"]):
            print("Review upstream workflow changes before publishing the source branch.")
        print("Source patch applicability and overlapping Chromium paths require a prepared candidate.")


def write_state(path, info):
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.NamedTemporaryFile(mode="w", dir=path.parent, delete=False) as temporary:
        json.dump(info, temporary, indent=2)
        temporary.write("\n")
    Path(temporary.name).replace(path)


def clean_checkout(repository, status_args=()):
    dirty = git("status", "--porcelain", *status_args, cwd=repository)
    if dirty:
        lines = dirty.splitlines()
        preview = "\n".join(f"  {line}" for line in lines[:10])
        if len(lines) > 10:
            preview += f"\n  ... ({len(lines) - 10} more)"
        raise UpdateError(
            f"Save staged, tracked and untracked work in {repository} first\n{preview}"
        )


def candidate_recovery_message(reason, checkout, workspace, ident, *, needs_sync=False):
    lines = [reason]
    if checkout is None or ident is None:
        return "\n".join(lines)
    seed = workspace / "chromium-seed"
    if seed.is_file():
        lines.append(f"Seed metadata is intact at {seed}; existing stable Chromium objects will be reused.")
    lines.append("Recover and resume the candidate workspace without deleting existing caches:")
    lines.append(f"  cd {checkout}")
    if not (checkout / "vanadium/.git").exists():
        lines.append("  git submodule update --init -- vanadium")
        lines.append("  VANADIUM_TAG=$(sed -n 's/^VANADIUM_TAG=//p' dev/versions.env)")
        lines.append('  git -C vanadium fetch --depth=1 origin "refs/tags/${VANADIUM_TAG}:refs/tags/${VANADIUM_TAG}"')
    lines.append(f"  export TITANIUM_WORKSPACE={workspace}")
    if needs_sync:
        lines.append("  ./dev.sh sync")
    lines.append("  ./dev.sh patch")
    lines.append("  ./dev.sh build")
    lines.append(f"  cd {ROOT} && ./dev.sh update --verify --candidate {ident}")
    return "\n".join(lines)


def check_source(workspace, expected=None, *, checkout=None, ident=None):
    src = workspace / "src"
    if not (src / ".git").exists():
        if expected is None:
            return
        raise UpdateError(candidate_recovery_message(
            f"Candidate Chromium checkout not found at {src} (sync has not been run yet).",
            checkout, workspace, ident, needs_sync=True))
    state = workspace / "state"
    require(not (state / "pending").exists(), f"Recover the pending source stage in {state}")
    require(git("rev-parse", "--show-toplevel", cwd=src) == str(src),
            f"Expected a separate Chromium checkout at {src}")
    clean_checkout(src, ("--untracked-files=no", "--ignore-submodules=all"))
    if expected is not None:
        origin_marker = state / "titanium-origin"
        if not origin_marker.is_file():
            raise UpdateError(candidate_recovery_message(
                f"Candidate patch state is incomplete ({origin_marker} is missing).",
                checkout, workspace, ident, needs_sync=False))
        require(origin_marker.read_text().strip() == expected["TITANIUM_COMMIT"],
                "Workspace does not match the Titanium pin")
        version_file = git("show", f"{expected['CHROMIUM_COMMIT']}:chrome/VERSION", cwd=src)
        version = ".".join(find(rf"^{key}=(\d+)$", version_file, key)
                           for key in ("MAJOR", "MINOR", "BUILD", "PATCH"))
        require(version == expected["CHROMIUM_VERSION"], "Chromium VERSION differs from the pin")
        git("merge-base", "--is-ancestor", expected["CHROMIUM_COMMIT"], "HEAD", cwd=src)
        crx_path = workspace / "inputs/titanium.crx"
        if not crx_path.is_file():
            raise UpdateError(candidate_recovery_message(
                f"Candidate extension input is missing at {crx_path}.",
                checkout, workspace, ident, needs_sync=True))
        require(command("sha256sum", str(crx_path)).split()[0]
                == expected["EXTENSION_SHA256"], "Candidate CRX differs from the pin")
        depot_tools = workspace / "depot_tools"
        if not (depot_tools / ".git").exists():
            raise UpdateError(candidate_recovery_message(
                f"Candidate depot_tools checkout is missing at {depot_tools}.",
                checkout, workspace, ident, needs_sync=True))
        require(git("rev-parse", "HEAD", cwd=depot_tools)
                == expected["DEPOT_TOOLS_COMMIT"], "depot_tools differs from the pin")
    personal = state / "personal"
    marker = personal if personal.exists() else state / "titanium"
    if not marker.is_file():
        if expected is not None:
            raise UpdateError(candidate_recovery_message(
                f"Candidate patch markers are missing in {state}.",
                checkout, workspace, ident, needs_sync=False))
        raise UpdateError("Prepare and record the current Chromium source before updating")
    fields = marker.read_text().split()
    require(git("rev-parse", "HEAD", cwd=src) == fields[int(personal.exists())],
            "Chromium contains commits outside the recorded patch stack")
    for subrepo, (stage, column) in STAGES.items():
        repo = src / subrepo
        require(git("rev-parse", "--show-toplevel", cwd=repo) == str(repo),
                f"Expected the managed dependency at {repo}")
        require(git("rev-parse", "HEAD", cwd=repo) == (state / stage).read_text().split()[column],
                f"Dependency {repo} differs from its recorded commit")
        clean_checkout(repo, ("--ignore-submodules=untracked",))
    if expected and not personal.exists():
        raise UpdateError(candidate_recovery_message(
            "Apply the candidate personal patches first.",
            checkout, workspace, ident, needs_sync=False))


def review_location(workspace, ident):
    require(re.fullmatch(r"[0-9a-f]{12}-[0-9a-f]{12}", ident), "Invalid candidate ID")
    return workspace / "updates" / ident


def apply_plan(plan, repository, updates_root, stable_workspace=None):
    stable_workspace = updates_root if stable_workspace is None else stable_workspace
    require(plan["available"], "No forward update for the selected ref")
    clean_checkout(ROOT, ("--ignore-submodules=none",))
    updates_root.mkdir(parents=True, exist_ok=True)
    stable_workspace.mkdir(parents=True, exist_ok=True)
    with (stable_workspace / "build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        check_source(stable_workspace)
        location = review_location(updates_root, plan["id"])
        state = location / "plan.json"
        checkout = location / "checkout"
        branch = f"titanium-update/{plan['id']}"
        if state.exists():
            old = json.loads(state.read_text())
            require(old["base"] == plan["base"] and old["candidate"] == plan["candidate"],
                    f"Candidate already belongs to another base: {location}")
        else:
            git("fetch", "--quiet", "--no-tags", "--no-write-fetch-head", str(repository),
                f"refs/heads/candidate:refs/titanium-updates/{plan['id']}")
            write_state(state, {**plan, "status": "starting"})
        try:
            if not (checkout / ".git").is_file():
                git("worktree", "add", "-b", branch, str(checkout), plan["base"])
            require(git("symbolic-ref", "--short", "HEAD", cwd=checkout) == branch,
                    f"Expected {branch} in {checkout}")
            clean_checkout(checkout, ("--ignore-submodules=none",))
            commit = plan["candidate"]["TITANIUM_COMMIT"]
            require(git("cat-file", "-t", commit, cwd=checkout) == "commit",
                    "Fetched candidate does not match the plan")
            git("merge", "--no-edit", "--no-ff", "--no-overwrite-ignore", commit, cwd=checkout)
            pins_file = checkout / "dev/versions.env"
            previous = pinned(pins_file.read_text())
            if previous != plan["candidate"]:
                require(previous == plan["current"], "Review local pin changes before continuing")
                pins_file.write_text(render_pins(pins_file.read_text(), plan["candidate"]))
                git("add", "--", "dev/versions.env", cwd=checkout)
                git("commit", "-m", f"Pin Titanium update candidate {plan['id']}", cwd=checkout)
        except (OSError, UpdateError) as exc:
            write_state(state, {**plan, "status": "apply-failed", "reason": str(exc)})
            raise UpdateError(f"{exc}\nCandidate worktree retained at {checkout}") from exc
        reuse_inputs(location / "workspace", stable_workspace, plan)
        write_state(state, {**plan, "status": "prepared"})
    print(f"Candidate branch {branch}\nCheckout {checkout}\nWorkspace {location / 'workspace'}")


def reuse_inputs(target, stable, plan):
    if not (stable / "src/.git").exists():
        return
    target.mkdir(parents=True, exist_ok=True)
    with (target / "build.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        seed = target / "chromium-seed"
        if not seed.exists():
            seed.write_text(f"{stable / 'src'}\t{plan['current']['CHROMIUM_COMMIT']}\n")
        inputs = target / "inputs"
        inputs.mkdir(exist_ok=True)
        names = []
        if plan["current"]["EXTENSION_SHA256"] == plan["candidate"]["EXTENSION_SHA256"]:
            names.append("titanium.crx")
        if not any(change.split("\t")[-1] == ".gclient" for change in plan["changes"]):
            names.extend(("filter_lists_easylist.txt", "filter_lists_easylist.txt.sha256"))
        for name in names:
            source, destination = stable / "inputs" / name, inputs / name
            if source.is_file() and not destination.exists():
                with tempfile.NamedTemporaryFile(dir=inputs, delete=False) as temporary:
                    with source.open("rb") as original:
                        shutil.copyfileobj(original, temporary)
                Path(temporary.name).replace(destination)


def render_pins(text, target):
    text = re.sub(r"^# Titanium " + SHA + r"$", f"# Titanium {target['TITANIUM_COMMIT']}",
                  text, flags=re.M)
    for name in PIN_KEYS:
        text = re.sub(rf"^{name}=.*$", lambda _: f"{name}={target[name]}", text, flags=re.M)
    return text


def patch_paths(checkout):
    paths = set()
    for patch in (checkout / "patches/yeongdu").glob("*.patch"):
        # Chromium paths in the maintained patch series use Git's unquoted path form.
        paths.update(re.findall(r"^\+\+\+ b/([^\t\n]+)$", patch.read_text(), re.M))
        paths.update(re.findall(r"^--- a/([^\t\n]+)$", patch.read_text(), re.M))
    return paths


def review_overlap(location, stable_workspace, workspace, plan):
    stable_state = stable_workspace / "state/titanium"
    if not stable_state.is_file():
        print("Upstream/personal path overlap unavailable without the stable Chromium baseline.")
        return
    stable = stable_state.read_text().split()[0]
    target = (workspace / "state/titanium").read_text().split()[0]
    scratch = location / "compare"
    src = workspace / "src"
    # Use an ephemeral object database with both baselines as read-only alternates.
    with tempfile.TemporaryDirectory(prefix=scratch.name, dir=location) as temp:
        git("init", "--bare", "--quiet", cwd=temp)
        objects = [git("rev-parse", "--path-format=absolute", "--git-path", "objects", cwd=repo)
                   for repo in (stable_workspace / "src", src)]
        (Path(temp) / "objects/info/alternates").write_text("\n".join(objects) + "\n")
        changed = set(git("diff", "--name-only", stable, target, cwd=temp).splitlines())
    overlap = sorted(changed & patch_paths(location / "checkout"))
    if overlap:
        print("Review upstream changes in files also touched by personal patches:")
        print("\n".join(f"  {path}" for path in overlap))
    else:
        print("No file overlap between the changed Titanium baseline and personal patches.")
    for change in plan["changes"]:
        if ".github/workflows/" in change:
            print(f"Review workflow change: {change}")


def check_xtb(src, paths):
    for path in sorted(paths):
        if not path.endswith(".xtb") or not (src / path).is_file():
            continue
        seen = set()
        for item in ElementTree.parse(src / path).iter("translation"):
            name = item.attrib.get("id")
            require(name and name not in seen, f"Duplicate or missing GRIT translation ID in {path}: {name}")
            seen.add(name)
    print("Personal XTB files passed duplicate translation ID checks.")


def check_apks(checkout, workspace, apk, previous):
    args_in = workspace / "src/out/TitaniumDevARM64/args.gn"
    build_ninja = args_in.with_name("build.ninja")
    require(build_ninja.is_file() and args_in.is_file(), "Build the candidate ARM64 APK first")
    args = args_in.read_text()
    package = find(r"^YEONGDU_PACKAGE_ID=([^\s]+)$", (checkout / "dev/yeongdu.env").read_text(),
                   "personal package")
    require(find(r'^chrome_public_manifest_package\s*=\s*"([^"]+)"$', args, "GN package") == package,
            "GN package differs from the personal package")
    require(find(r'^target_cpu\s*=\s*"([^"]+)"$', args, "GN target CPU") == "arm64",
            "Candidate GN target is not ARM64")
    src = workspace / "src"
    env = {**os.environ, "DEPOT_TOOLS_UPDATE": "0",
           "PATH": f"{workspace / 'depot_tools'}:{os.environ['PATH']}"}
    flags = command(str(src / "buildtools/linux64/gn"), "args", "out/TitaniumDevARM64",
                    "--list", "--short", cwd=src, env=env)
    for flag in ("enable_extensions_core", "is_desktop_android"):
        require(find(rf"^{flag}\s*=\s*(true|false)$", flags, f"effective {flag}") == "true",
                f"Unexpected effective {flag}; review candidate extension support")
    print("GN extension flags: " + ", ".join(
        line for line in flags.splitlines()
        if re.match(r"^(enable_extensions(?:_core)?|is_desktop_android) =", line)))
    config = (src / "build/config/android/config.gni").read_text()
    sdk = find(r'^\s*public_android_sdk_build_tools_version\s*=\s*"([^"]+)"$', config,
               "Android build-tools pin")
    tools = src / "third_party/android_sdk/public/build-tools" / sdk
    env["JAVA_HOME"] = str(src / "third_party/jdk/current")
    env["PATH"] = f"{env['JAVA_HOME']}/bin:{env['PATH']}"

    def apk_info(path):
        badging = command(str(tools / "aapt"), "dump", "badging", str(path))
        actual, version = find(r"^package: name='([^']+)' versionCode='(\d+)'", badging,
                               "APK package and versionCode")
        require(actual == package, f"Unexpected package in {path}: {actual}")
        require(find(r"^native-code:\s*(.+)$", badging, "APK ABI") == "'arm64-v8a'",
                f"Unexpected APK ABI in {path}")
        signatures = command(str(tools / "apksigner"), "verify", "--print-certs", str(path),
                             env=env)
        certificates = set(re.findall(r"^Signer #\d+ certificate SHA-256 digest: (\S+)$",
                                       signatures, re.M))
        require(certificates, f"No verified signer certificates in {path}")
        return int(version), certificates

    old_version, old_signers = apk_info(previous)
    new_version, new_signers = apk_info(apk)
    require(new_version > old_version, f"versionCode must increase ({old_version} -> {new_version})")
    require(old_signers == new_signers, "Candidate signer certificates differ from the previous APK")
    print(f"ARM64 package, verified signer and versionCode passed ({old_version} -> {new_version}).")


def resolve_active_workspace(workspace, explicit):
    if explicit:
        return workspace
    pointer = workspace / "active-workspace"
    if not pointer.is_file():
        return workspace
    target = pointer.read_text(encoding="utf-8").splitlines()[0].strip() if pointer.read_text(encoding="utf-8").strip() else ""
    if not target:
        return workspace
    path = Path(target)
    return (path if path.is_absolute() else ROOT / path).resolve()


def use_candidate(args, updates_root, stable_workspace=None):
    stable_workspace = updates_root if stable_workspace is None else stable_workspace
    location = review_location(updates_root, args.candidate)
    state = location / "plan.json"
    plan = json.loads(state.read_text())
    checkout = location / "checkout"
    candidate_workspace = location / "workspace"

    if args.action == "rollback":
        clean_checkout(ROOT, ("--ignore-submodules=none",))
        require(git("rev-parse", "HEAD") == plan["base"],
                "Stable HEAD moved. Use the recorded stable commit in a separate checkout.")
        require(pinned((ROOT / "dev/versions.env").read_text()) == plan["current"],
                "Stable pins changed. Restore them in a separate checkout before building.")
        check_source(stable_workspace, plan["current"] if (stable_workspace / "src/.git").exists() else None)
        write_state(state, {**plan, "status": "rolled-back"})
        print(f"Stable checkout {ROOT} at {plan['base']}\nStable workspace {stable_workspace}")
        print(f"Candidate retained at {checkout}. Use the stable checkout and workspace for builds.")
        return

    require(plan["status"] != "rolled-back", "Resume the candidate with --apply before verification")
    require(git("symbolic-ref", "--short", "HEAD", cwd=checkout) == f"titanium-update/{args.candidate}",
            "Candidate worktree has the wrong branch checked out")
    clean_checkout(checkout, ("--ignore-submodules=untracked",))
    git("merge-base", "--is-ancestor", plan["candidate"]["TITANIUM_COMMIT"], "HEAD", cwd=checkout)
    expected = pinned((checkout / "dev/versions.env").read_text())
    require(expected == plan["candidate"], "Candidate pins differ from the recorded plan")
    submodule = git("ls-tree", "HEAD", "vanadium", cwd=checkout)
    require(submodule.split()[2] == expected["VANADIUM_COMMIT"], "Candidate Vanadium gitlink differs")
    if args.apk:
        require(args.apk.is_file() and args.previous_apk.is_file(), "Both APKs must exist")
    if not candidate_workspace.is_dir():
        raise UpdateError(candidate_recovery_message(
            f"Candidate workspace directory not found at {candidate_workspace}.",
            checkout, candidate_workspace, args.candidate, needs_sync=True))
    try:
        with (candidate_workspace / "build.lock").open("a") as lock:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
            check_source(candidate_workspace, expected, checkout=checkout, ident=args.candidate)
            print(command("bash", "./dev.sh", "update", "--local", "--applied", cwd=checkout,
                          env={**os.environ, "TITANIUM_WORKSPACE": str(candidate_workspace)}))
            check_xtb(candidate_workspace / "src", patch_paths(checkout))
            review_overlap(location, stable_workspace, candidate_workspace, plan)
            if args.apk:
                check_apks(checkout, candidate_workspace, args.apk, args.previous_apk)
    except (OSError, UpdateError, ElementTree.ParseError) as exc:
        write_state(state, {**plan, "status": "verify-failed", "reason": str(exc)})
        raise
    write_state(state, {**plan, "status": "apk-checked" if args.apk else "patches-checked",
                        "verified_head": git("rev-parse", "HEAD", cwd=checkout)})
    if not args.apk:
        print("GN and APK checks pending. Re-run with --apk and --previous-apk after building.")
    print("Device, privacy, extension and runtime regression tests require separate validation.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    actions = parser.add_mutually_exclusive_group()
    for option in ("check", "preview", "apply", "verify", "rollback"):
        actions.add_argument(f"--{option}", dest="action", action="store_const", const=option)
    parser.set_defaults(action="check")
    parser.add_argument("--ref", help="main or exact Git tag; defaults to the latest official release")
    parser.add_argument("--expect", help="require this full Titanium commit SHA before applying")
    parser.add_argument("--json", action="store_true", help="print a machine-readable check or preview")
    parser.add_argument("--candidate", help="candidate ID for verify or rollback")
    parser.add_argument("--apk", type=lambda s: Path(s).resolve())
    parser.add_argument("--previous-apk", type=lambda s: Path(s).resolve())
    args = parser.parse_args()
    read_only = args.action in {"check", "preview"}
    require(not args.json or read_only, "--json is for check and preview")
    require(not args.expect or (args.action == "apply" and re.fullmatch(SHA, args.expect)),
            "--expect requires --apply and a full commit SHA")
    require(args.action not in {"verify", "rollback"} or args.candidate,
            "--candidate is required for verify and rollback")
    require(not args.candidate or args.action in {"apply", "verify", "rollback"},
            "--candidate is for apply, verify or rollback")
    require(not args.ref or not args.candidate, "--ref selects a new candidate")
    require(bool(args.apk) == bool(args.previous_apk) and (not args.apk or args.action == "verify"),
            "Use both APK paths with --verify")
    explicit_workspace = "TITANIUM_WORKSPACE" in os.environ
    workspace = Path(os.environ.get("TITANIUM_WORKSPACE", ROOT / ".titanium-dev")).resolve()
    stable_workspace = resolve_active_workspace(workspace, explicit_workspace)
    for ws in (workspace, stable_workspace):
        require(ROOT != ws and ws not in ROOT.parents, "Choose a dedicated workspace")
        if ws.is_relative_to(ROOT):
            git("check-ignore", "-q", str(ws) + "/")
    if args.candidate and args.action != "apply":
        use_candidate(args, workspace, stable_workspace)
        return
    if args.action == "apply":
        clean_checkout(ROOT, ("--ignore-submodules=none",))
        check_source(stable_workspace)
    reference = (None if not args.ref else "refs/heads/main" if args.ref == "main" else
                 args.ref if args.ref.startswith("refs/") else f"refs/tags/{args.ref}")
    with tempfile.TemporaryDirectory(prefix="titanium-upstream-") as temp:
        repository = Path(temp)
        git("init", "--bare", "--quiet", cwd=repository)
        objects = git("rev-parse", "--path-format=absolute", "--git-path", "objects")
        (repository / "objects/info/alternates").write_text(objects + "\n")
        if args.candidate:
            plan = json.loads((review_location(workspace, args.candidate) / "plan.json").read_text())
            require(plan["base"] == git("rev-parse", "HEAD"),
                    "Stable HEAD no longer matches the candidate base")
            commit = plan["candidate"]["TITANIUM_COMMIT"]
            require(re.fullmatch(SHA, commit), "Invalid candidate commit in the plan")
            git("update-ref", "refs/heads/candidate", commit, cwd=repository)
        else:
            plan = make_plan(repository, reference, details=args.action == "preview")
        if args.action == "apply":
            require(not args.expect or args.expect == plan["candidate"]["TITANIUM_COMMIT"],
                    "Upstream ref moved since preview")
            apply_plan(plan, repository, workspace, stable_workspace)
        elif args.json:
            print(json.dumps(plan, indent=2))
        else:
            print_plan(plan, args.action == "preview")


if __name__ == "__main__":
    try:
        main()
    except (UpdateError, OSError, URLError, KeyError, ValueError, ElementTree.ParseError) as error:
        print(f"Update: {error}", file=sys.stderr)
        sys.exit(1)
