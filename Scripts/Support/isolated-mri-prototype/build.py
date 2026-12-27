#!/usr/bin/env python3
"""Build experimental disposable MRI dylibs for arm64 iOS or Simulator; never install."""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import re
import subprocess
import sys


HERE = Path(__file__).resolve().parent
REPO = HERE.parents[2]
# Minimum iOS of every core image; the app and its frameworks use the same.
IOS_DEPLOYMENT_TARGET = "16.0"
VERSIONS = {
    "18": ("ruby18", "libruby-static.a", "libruby18-ext.a"),
    "19": ("ruby19", "libruby-static.a", "libruby19-ext.a"),
    "31": ("ruby", "libruby.3.1-static.a", "libruby.3.1-ext.a"),
}
INPUTS = ["build.py", "source-fingerprints.json", "session-zone.h", "session-zone.c", "session-gc-observer.h",
          "session-environment.h", "session-environment.c", "session-environment-ruby.h",
          "session-stdio.h", "session-stdio.c", "session-stdio-interpose.c", "verify-stdio-link.py",
          "session-signal-mask.c", "verify-signal-mask-link.py",
          "session-signal-actions.h", "session-signal-actions.c",
          "session-signal-dispatch.h", "session-signal-dispatch.c",
          "session-signal-domain.h", "session-signal-domain.c", "verify-signal-domain-link.py",
          "session-dynamic-loader.h", "session-dynamic-loader.c", "verify-dynamic-loader-link.py",
          "session-ruby-signal-policy.h",
          "verify-environment-link.py", "build-encodings19.py",
          "session-zone18-dispose.c", "session-setjmp19.S", "ruby18.patch", "ruby19.patch", "ruby31.patch"]
TIME_INPUTS = ["session-time.h", "session-time-interpose.c", "session-time-zone.h", "session-time-zone.c",
               "session-time-format.h", "session-time-format.c", "session-time-format-internal.h",
               "session-locale.h", "session-locale.c", "verify-time-link.py", "TIME_LOCALE_DESIGN.md"] + [
    "vendor/tzcode2026e/" + name for name in ("LICENSE", "README", "version", "localtime.c", "private.h",
                                             "tzfile.h", "tzdir.h", "provenance.json", "weekday-overflow.patch")
] + ["vendor/darwin-strftime/" + name for name in ("strftime-upstream.c", "strftime-private.c",
                                                  "provenance.json", "session-context.patch", "ACKNOWLEDGEMENT.txt")]


def sha(path):
    with path.open("rb") as stream:
        digest = hashlib.sha256()
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def inside(path, parent):
    return path == parent or parent in path.parents


def run(args, *, cwd=None, log=None, timeout=None):
    if log is None:
        return subprocess.check_output(args, cwd=cwd, text=True, stderr=subprocess.STDOUT,
                                       timeout=timeout).strip()
    with log.open("w") as stream:
        subprocess.run(args, cwd=cwd, check=True, stdout=stream, stderr=subprocess.STDOUT,
                       timeout=timeout)


def checked_relative(name):
    path = Path(name)
    if path.is_absolute() or not path.parts or any(p in (".", "..") for p in path.parts):
        raise ValueError("Unsafe fingerprint path: " + name)
    return path


def adapt_makefile(text, source, clone, dependencies, output, sdk, header, version, platform, scheduler="interval", signal_domain="native"):
    # Preserve configure results; retarget only the copied, already configured core.
    text, sdks = re.subn(r"/[^\s]+/iPhoneOS[^/\s]*\.sdk", str(sdk), text)
    text = re.sub(r"-miphoneos-version-min=[\d.]+", "", text)
    target = "arm64-apple-ios" + IOS_DEPLOYMENT_TARGET + ("-simulator" if platform == "iphonesimulator" else "")
    text, targets = re.subn(r"arm64-apple-ios[\d.]+(?![-\w.])", target, text)
    if not sdks or not targets:
        raise ValueError("Expected configured device SDK/target not found in " + version)
    text = text.replace(str(source), str(clone))
    text = text.replace(str(dependencies / "build-iphoneos-arm64"),
                        str(dependencies / ("build-" + platform + "-arm64")))
    # No install target is executed; keep prefix writable and independent anyway.
    text, prefixes = re.subn(r"(?m)^prefix\s*=.*$", "prefix = " + str(output / "unused-install-prefix"), text)
    flag = "CFLAGS_NO_ARCH" if version == "31" else "CFLAGS"
    defines = "-DRPGMR_USE_PTHREAD_TLS " if version == "31" else (
        "-DRPGMR_RUBY18_ZONE -DRPGMR_RGSS_LEGACY_RUBY18 " if version == "18" else "")
    # 1.8 and 1.9 free every dead object's buffer while the game is stopped for
    # a collection; 3.1 embeds small objects and frees little there.
    if version in ("18", "19"):
        defines += "-DRPGMR_SESSION_DIRECT_FREE "
    if version == "18" and scheduler == "cooperative":
        defines += "-DRPGMR_SESSION_COOPERATIVE_THREADS "
    if signal_domain == "private":
        defines += "-DRPGMR_PRIVATE_SIGNAL_DOMAIN -DRPGMR_SESSION_RUBY_DIALECT=" + version + " "
    text, injected = re.subn(r"(?m)^" + flag + r"\s*=\s*",
                            flag + " = " + defines + "-include " + str(header) + " -I" + str(header.parent) + " ", text, count=1)
    if injected != 1 or prefixes != 1 or (platform == "iphonesimulator" and
            ("iPhoneOS.platform" in text or "build-iphoneos-arm64" in text)):
        raise ValueError("Makefile retargeting incomplete for " + version)
    return text


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--dependencies-root", type=Path, required=True,
                        help="Explicit cached Dependencies with sources/ruby18,ruby19,ruby and simulator lib/")
    parser.add_argument("--output", type=Path, required=True,
                        help="New nonexistent output directory outside checkout and dependencies/cache")
    parser.add_argument("--platform", choices=["iphonesimulator", "iphoneos"], default="iphonesimulator")
    parser.add_argument("--versions", nargs="+", choices=list(VERSIONS), default=list(VERSIONS),
                        help="Build only these MRI versions (default: 18 19 31)")
    parser.add_argument("--ruby18-scheduler", choices=["interval", "cooperative"], default="interval",
                        help="Experimental A/B profile; cooperative uses MRI's existing instruction ticks without the process timer")
    parser.add_argument("--standard-streams", choices=["host", "private"], default="host",
                        help="Experimental private standard-stream adapter; requires explicit initialization and teardown, not a complete I/O sandbox")
    parser.add_argument("--signal-masks", choices=["native", "worker"], default="native",
                        help="Route image sigprocmask calls to pthread_sigmask on the leased worker; not complete signal isolation")
    parser.add_argument("--signal-domain", choices=["native", "private"], default="native",
                        help="Experimental private actions and leased native workers; self-signal Ruby adapter not yet adopted")
    parser.add_argument("--time-context", choices=["host", "private"], default="host",
                        help="Explicit session TZ/locale and libc time adapters; init after ENV/STDIO, destroy after joins before ENV/zone")
    parser.add_argument("--dynamic-loading", choices=["native", "disabled"], default="native",
                        help="Image-local dlopen restricted to bootstrap libSystem, then sealed before Ruby; explicit lifecycle required")
    parser.add_argument("--dry-run", action="store_true", help="Validate inputs and print plan; writes nothing")
    parser.add_argument("--prepare-only", action="store_true", help="Clone, patch, hash, and retarget; do not compile")
    args = parser.parse_args()
    if args.dry_run and args.prepare_only:
        parser.error("Choose dry-run or prepare-only, not both")
    if args.time_context == "private" and args.signal_domain != "private":
        parser.error("Private time profile requires the private signal domain and its joined-worker lifecycle")
    if args.dynamic_loading == "disabled" and args.time_context != "private":
        parser.error("Disabled native loading requires the fully private time/signal/stdio lifecycle")
    if args.signal_domain == "private":
        if args.signal_masks != "worker" or args.standard_streams != "private":
            parser.error("Private signal domain requires worker masks and private standard streams")
        if "18" in args.versions and args.ruby18_scheduler != "cooperative":
            parser.error("Private MRI18 signals require the timer-free cooperative scheduler")
    versions = {version: VERSIONS[version] for version in args.versions}
    dependencies, output = args.dependencies_root.resolve(), args.output.resolve()
    if output.exists() or inside(output, REPO) or inside(output, dependencies) or inside(dependencies, output):
        parser.error("Output must be new, outside checkout/dependencies and not their ancestor")
    # Cache siblings must also remain untouched.
    cache_root = next((p for p in dependencies.parents if p.name == "Caches"), None)
    if cache_root and inside(output, cache_root):
        parser.error("Output cannot be inside the cache tree")
    if any(char.isspace() or char in "#$:" for char in str(output)):
        parser.error("Use output without spaces, Make expansion characters or ':'")
    inputs = {name: (HERE / name).read_bytes() for name in INPUTS + (TIME_INPUTS if args.time_context == "private" else [])}
    fingerprints = json.loads(inputs["source-fingerprints.json"])
    source_files, archives, makefiles = {}, {}, {}
    lib = dependencies / ("build-" + args.platform + "-arm64/lib")
    for version, (folder, _, ext) in versions.items():
        source = dependencies / "sources" / folder
        if not source.is_dir() or not (source / "Makefile").is_file():
            parser.error("Missing configured cached source: " + str(source))
        # cp preserves symlinks; prohibit any cloned build escape through them.
        if any(p.is_symlink() for p in source.rglob("*")):
            parser.error("Source symlinks require manual review: " + str(source))
        makefiles[version] = {"path": str(source / "Makefile"), "sha256": sha(source / "Makefile")}
        expected = fingerprints["files"][version]
        patch_paths = set(re.findall(r"(?m)^\+\+\+ b/([^\t\n]+)", inputs["ruby" + version + ".patch"].decode()))
        if patch_paths != set(expected):
            parser.error("Patch paths and pinned fingerprint set differ for MRI" + version)
        source_files[version] = {}
        for name, pinned in expected.items():
            path = source / checked_relative(name)
            actual = sha(path)
            if actual != pinned["before"]:
                parser.error("Pinned BEFORE SHA mismatch: " + str(path))
            source_files[version][name] = {"path": str(path), "sha256": actual}
        names = [ext] + (["libruby" + version + "-static.a"] if version != "31" else [])
        for name in names:
            archives[name] = {"path": str(lib / name), "sha256": sha(lib / name)}
    # FGplay 2 links no OpenSSL (Docs/FGPLAY2_OPENSSL_IOS.md): its licence is not
    # GPL-compatible. Refuse dependencies still built with Ruby's openssl ext.
    if "31" in versions:
        members = run(["xcrun", "ar", "t", str(lib / "libruby.3.1-ext.a")]).split()
        if any(m.startswith(("ossl", "openssl")) for m in members):
            parser.error("libruby.3.1-ext.a contains Ruby's openssl extension; rebuild the "
                         "dependencies with Scripts/dev/build-ios-deps.sh")
    if "19" in versions:
        initializer = dependencies / "ruby19/extinit.c"
        archives["ruby19/extinit.c"] = {"path": str(initializer), "sha256": sha(initializer)}
    sdk = Path(run(["xcrun", "--sdk", args.platform, "--show-sdk-path"]))
    target = "arm64-apple-ios" + IOS_DEPLOYMENT_TARGET + ("-simulator" if args.platform == "iphonesimulator" else "")
    common = ["xcrun", "clang", "-target", target, "-isysroot", str(sdk)]
    receipt = {
        "schema": 1, "status": "validated-only", "experimentalOnly": True,
        "appLinked": False, "deviceBuild": args.platform == "iphoneos", "platform": args.platform, "createdUTC": datetime.datetime.now(datetime.timezone.utc).isoformat(),
        "dependenciesRoot": str(dependencies), "output": str(output), "sourceFingerprints": fingerprints,
        "inputSHA256": {name: hashlib.sha256(data).hexdigest() for name, data in inputs.items()},
        "sdk": str(sdk), "sdkVersion": run(["xcrun", "--sdk", args.platform, "--show-sdk-version"]),
        "xcode": run(["xcodebuild", "-version"]), "compiler": run(["xcrun", "clang", "--version"]),
        "cachedPatchedSourceFiles": source_files, "cachedMakefiles": makefiles,
        "cachedArchives": archives, "commands": [], "results": {},
        "environmentIsolationABI": 1,
        "standardStreamsABI": 1 if args.standard_streams == "private" else 0,
        "openSSL": "none",
        "workerSignalMaskABI": 1 if args.signal_masks == "worker" else 0,
        "privateSignalDomainABI": 1 if args.signal_domain == "private" else 0,
        "privateTimeLocaleABI": 1 if args.time_context == "private" else 0,
        "cleanupCompletionABI": 1,
        "nativeWorkerJoinABI": 1 if args.signal_domain == "private" else 0,
        "privateDynamicLoaderABI": 1 if args.dynamic_loading == "disabled" else 0,
        "ruby18Scheduler": args.ruby18_scheduler if "18" in versions else None,
        "limits": "Experimental pure MRI dylibs. Explicit environment initialization required before any Ruby initialization. Hidden image-local libc ENV entrypoints include statically linked extensions/bindings; verify bindings and exports. No app linkage, installation, game, physical execution or performance validation. Extensions reused from explicit cache; not rebuilt with zone allocator.",
    }
    for version, (folder, _, _) in versions.items():
        source = dependencies / "sources" / folder
        adapt_makefile((source / "Makefile").read_text(), source, output / ("ruby" + version),
                       dependencies, output, sdk, output / "inputs/session-zone.h", version, args.platform, args.ruby18_scheduler, args.signal_domain)
    if args.dry_run:
        receipt["plan"] = ["cp -cR sources per version", "verify BEFORE", "patch -p1 --fuzz=0", "verify AFTER",
                           "retarget copied Makefile", "delete copied .o/core archive", "make -j3 core target",
                           "compile zone/dispose", "replace dynamic extension/encoding loaders with cached static initializers", "extract cached simulator MRI18 setjmp; compile MRI19 no-signal thunks",
                           "link dylibs with forced core + cached static ext + resolv/z/CF", "verify originals and receipt"]
        print(json.dumps(receipt, indent=2))
        return 0
    output.mkdir()
    (output / "inputs").mkdir()
    for name, data in inputs.items():
        destination = output / "inputs" / name
        destination.parent.mkdir(parents=True, exist_ok=True)
        destination.write_bytes(data)

    def command(argv, cwd=None, log=None):
        receipt["commands"].append({"argv": argv, "cwd": str(cwd or output), "log": str(log) if log else None})
        return run(argv, cwd=cwd or output, log=log)

    try:
        for version, (folder, core_name, _) in versions.items():
            source, clone = dependencies / "sources" / folder, output / ("ruby" + version)
            command(["/bin/cp", "-cR", str(source), str(clone)])
            for name, pinned in fingerprints["files"][version].items():
                if sha(clone / name) != pinned["before"]:
                    raise ValueError("Clone BEFORE hash mismatch: " + name)
            patch = output / "inputs" / ("ruby" + version + ".patch")
            if patch.stat().st_size:
                command(["/usr/bin/patch", "--batch", "--fuzz=0", "-p1", "-i", str(patch)],
                        cwd=clone, log=output / ("ruby" + version + "-patch.log"))
            patched = {}
            for name, pinned in fingerprints["files"][version].items():
                actual = sha(clone / name)
                if actual != pinned["after"]:
                    raise ValueError("Pinned AFTER SHA mismatch: " + name)
                patched[name] = actual
            makefile = clone / "Makefile"
            makefile.write_text(adapt_makefile(makefile.read_text(), source, clone, dependencies, output,
                                               sdk, output / "inputs/session-zone.h", version, args.platform, args.ruby18_scheduler, args.signal_domain))
            removed = 0
            for obj in clone.rglob("*.o"):
                obj.unlink()
                removed += 1
            (clone / core_name).unlink(missing_ok=True)
            receipt["results"][version] = {"patchedSHA256": patched, "makefileSHA256": sha(makefile),
                                           "initialObjectsRemoved": removed, "coreTarget": core_name}
        receipt["status"] = "prepared-only"
        if not args.prepare_only:
            for unit in ("session-zone", "session-zone18-dispose", "session-environment"):
                command(common + ["-O2", "-c", str(output / "inputs" / (unit + ".c")),
                                  "-o", str(output / (unit + ".o"))], log=output / (unit + "-compile.log"))
            if args.standard_streams == "private":
                command(common + ["-O2", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden",
                                  "-c", str(output / "inputs/session-stdio-interpose.c"),
                                  "-o", str(output / "session-stdio.o")], log=output / "session-stdio-compile.log")
            if args.signal_masks == "worker":
                command(common + ["-O2", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden",
                                  "-c", str(output / "inputs/session-signal-mask.c"),
                                  "-o", str(output / "session-signal-mask.o")], log=output / "session-signal-mask-compile.log")
            signal_units = ("session-signal-actions", "session-signal-dispatch", "session-signal-domain") if args.signal_domain == "private" else ()
            for unit in signal_units:
                command(common + ["-O2", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden",
                                  "-c", str(output / "inputs" / (unit + ".c")),
                                  "-o", str(output / (unit + ".o"))], log=output / (unit + "-compile.log"))
            time_units = ("session-time-interpose", "session-time-zone", "session-time-format", "session-locale") if args.time_context == "private" else ()
            for unit in time_units:
                command(common + ["-O2", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden",
                                  "-c", str(output / "inputs" / (unit + ".c")),
                                  "-o", str(output / (unit + ".o"))], log=output / (unit + "-compile.log"))
            if args.dynamic_loading == "disabled":
                command(common + ["-O2", "-std=c11", "-Wall", "-Wextra", "-Werror", "-fvisibility=hidden",
                                  "-c", str(output / "inputs/session-dynamic-loader.c"),
                                  "-o", str(output / "session-dynamic-loader.o")],
                        log=output / "session-dynamic-loader-compile.log")
            for version, (_, core_name, ext) in versions.items():
                clone = output / ("ruby" + version)
                command(["/usr/bin/make", "-j3", core_name], cwd=clone,
                        log=output / ("ruby" + version + "-make.log"))
                core = clone / core_name
                members = command(["xcrun", "ar", "t", str(core)]).splitlines()
                replaced = []
                if "dmyext.o" in members:
                    command(["xcrun", "ar", "d", str(core), "dmyext.o"])
                    replaced.append("dmyext.o")
                if version == "31":
                    # The freshly rebuilt core contains the dynamic Init_enc
                    # loader. iOS ships these encodings in the static extension
                    # archive: retaining dmyenc.o satisfies Init_enc too early
                    # and silently omits Encoding::UTF_8 and all transcoders.
                    extension_members = command(["xcrun", "ar", "t", str(lib / ext)]).splitlines()
                    if "dmyenc.o" not in members or "encinit.o" not in extension_members:
                        raise ValueError("MRI31 needs the reviewed static encoding initializer")
                    command(["xcrun", "ar", "d", str(core), "dmyenc.o"])
                    replaced.append("dmyenc.o")
                receipt["results"][version]["replacedDynamicInitializers"] = replaced
                extra = [str(output / "session-zone18-dispose.o")] if version == "18" else []
                if args.standard_streams == "private": extra.append(str(output / "session-stdio.o"))
                if args.signal_masks == "worker": extra.append(str(output / "session-signal-mask.o"))
                extra.extend(str(output / (unit + ".o")) for unit in signal_units)
                extra.extend(str(output / (unit + ".o")) for unit in time_units)
                if args.dynamic_loading == "disabled": extra.append(str(output / "session-dynamic-loader.o"))
                extension_archive = lib / ext
                if version == "18":
                    command(["xcrun", "ar", "x", str(lib / ("libruby" + version + "-static.a")),
                             "mkxp_setjmp_arm64.o"], cwd=clone)
                    extra.append(str(clone / "mkxp_setjmp_arm64.o"))
                if version == "19":
                    command(common + ["-c", str(output / "inputs/session-setjmp19.S"),
                                      "-o", str(clone / "mkxp_setjmp_arm64.o")],
                            log=output / "ruby19-setjmp-compile.log")
                    extra.append(str(clone / "mkxp_setjmp_arm64.o"))
                    encoding_output = output / "encodings19"
                    command([sys.executable, str(output / "inputs/build-encodings19.py"),
                             "--ruby-root", str(clone), "--output", str(encoding_output),
                             "--base-extensions", str(extension_archive),
                             "--base-initializer", str(dependencies / "ruby19/extinit.c"),
                             "--zone-header", str(output / "inputs/session-zone.h"),
                             "--platform", args.platform], log=output / "ruby19-encodings-build.log")
                    enc_receipt = json.loads((encoding_output / "receipt.json").read_text())
                    if enc_receipt["status"] != "built" or not enc_receipt["inputsUnchanged"]:
                        raise ValueError("Incomplete MRI19 static encoding package")
                    extension_archive = Path(enc_receipt["archive"])
                    receipt["results"][version]["encodingBuildReceiptSHA256"] = sha(encoding_output / "receipt.json")
                receipt["results"][version]["staticExtensionArchive"] = str(extension_archive)
                receipt["results"][version]["staticExtensionSHA256"] = sha(extension_archive)
                dylib = output / ("ruby" + version + "-session-zone.dylib")
                command(common + ["-dynamiclib", "-Wl,-force_load," + str(core),
                                  str(output / "session-zone.o"), str(output / "session-environment.o")]
                        + extra + [str(extension_archive),
                                   "-lz", "-lresolv", "-framework", "CoreFoundation", "-o", str(dylib)],
                        log=output / ("ruby" + version + "-link.log"))
                receipt["results"][version].update(coreSHA256=sha(core), dylib=str(dylib),
                                                      dylibSHA256=sha(dylib),
                                                      buildVersion=command(["xcrun", "vtool", "-show-build", str(dylib)]))
                env_receipt = output / ("ruby" + version + "-environment-link.json")
                command([sys.executable, str(output / "inputs/verify-environment-link.py"),
                         str(dylib), "--receipt", str(env_receipt)],
                        log=output / ("ruby" + version + "-environment-link.log"))
                receipt["results"][version]["environmentLinkReceiptSHA256"] = sha(env_receipt)
                receipt["results"][version]["environmentObjectSHA256"] = sha(output / "session-environment.o")
                if args.dynamic_loading == "disabled":
                    loader_receipt = output / ("ruby" + version + "-dynamic-loader-link.json")
                    command([sys.executable, str(output / "inputs/verify-dynamic-loader-link.py"),
                             str(dylib), "--receipt", str(loader_receipt)],
                            log=output / ("ruby" + version + "-dynamic-loader-link.log"))
                    receipt["results"][version]["privateDynamicLoaderObjectSHA256"] = sha(output / "session-dynamic-loader.o")
                    receipt["results"][version]["privateDynamicLoaderLinkReceiptSHA256"] = sha(loader_receipt)
                if args.time_context == "private":
                    time_receipt = output / ("ruby" + version + "-time-link.json")
                    command([sys.executable, str(output / "inputs/verify-time-link.py"),
                             str(dylib), "--receipt", str(time_receipt)],
                            log=output / ("ruby" + version + "-time-link.log"))
                    receipt["results"][version]["privateTimeLocaleObjectSHA256"] = {
                        unit: sha(output / (unit + ".o")) for unit in time_units}
                    receipt["results"][version]["privateTimeLocaleLinkReceiptSHA256"] = sha(time_receipt)
                if args.signal_domain == "private":
                    domain_receipt = output / ("ruby" + version + "-signal-domain-link.json")
                    command([sys.executable, str(output / "inputs/verify-signal-domain-link.py"),
                             str(dylib), "--receipt", str(domain_receipt)],
                            log=output / ("ruby" + version + "-signal-domain-link.log"))
                    receipt["results"][version]["privateSignalDomainObjectSHA256"] = {
                        unit: sha(output / (unit + ".o")) for unit in signal_units}
                    receipt["results"][version]["privateSignalDomainLinkReceiptSHA256"] = sha(domain_receipt)
                if args.signal_masks == "worker":
                    mask_receipt = output / ("ruby" + version + "-signal-mask-link.json")
                    command([sys.executable, str(output / "inputs/verify-signal-mask-link.py"),
                             str(dylib), "--receipt", str(mask_receipt)],
                            log=output / ("ruby" + version + "-signal-mask-link.log"))
                    receipt["results"][version]["workerSignalMaskObjectSHA256"] = sha(output / "session-signal-mask.o")
                    receipt["results"][version]["workerSignalMaskLinkReceiptSHA256"] = sha(mask_receipt)
                if args.standard_streams == "private":
                    stdio_receipt = output / ("ruby" + version + "-stdio-link.json")
                    command([sys.executable, str(output / "inputs/verify-stdio-link.py"),
                             str(dylib), "--receipt", str(stdio_receipt)],
                            log=output / ("ruby" + version + "-stdio-link.log"))
                    receipt["results"][version]["standardStreamsObjectSHA256"] = sha(output / "session-stdio.o")
                    receipt["results"][version]["standardStreamsLinkReceiptSHA256"] = sha(stdio_receipt)
                expected_platform = "IOSSIMULATOR" if args.platform == "iphonesimulator" else "IOS"
                actual_platform = re.search(r"(?m)^\s*platform\s+(\w+)\s*$", receipt["results"][version]["buildVersion"])
                if not actual_platform or actual_platform.group(1) != expected_platform:
                    raise ValueError("Unexpected dylib platform: " + str(dylib))
            receipt["status"] = "built"
    except Exception as error:
        receipt["status"] = "failed"
        receipt["error"] = str(error)
        raise
    finally:
        cached = [entry for v in source_files.values() for entry in v.values()] + list(makefiles.values()) + list(archives.values())
        receipt["originalsHashUnchanged"] = all(sha(Path(e["path"])) == e["sha256"] for e in cached)
        receipt["prototypeInputsUnchanged"] = all(sha(HERE / name) == digest for name, digest in receipt["inputSHA256"].items())
        (output / "receipt.json").write_text(json.dumps(receipt, indent=2) + "\n")
    if not receipt["originalsHashUnchanged"]:
        raise ValueError("Original cached inputs changed during build; see receipt")
    print(str(output / "receipt.json"))
    return 0


if __name__ == "__main__":
    try:
        sys.exit(main())
    except (ValueError, OSError, subprocess.CalledProcessError) as exc:
        print("Experimental MRI build failed: " + str(exc), file=sys.stderr)
        sys.exit(1)
