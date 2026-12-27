#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
UPSTREAM_DIR="$ROOT_DIR/ThirdParty/mkxp-z"
ARTIFACT_ROOT="$ROOT_DIR/BuildArtifacts/MKXP"
# FGplay 2 builds in its own folder and never rebuilds or seeds from a build
# folder that belongs to another checkout.
SAFE_BUILD_ROOT="${MKXP_BUILD_ROOT:-$HOME/FGplay2Work/MacEngineBuild/mkxp-z}"
case "$SAFE_BUILD_ROOT" in
  *[[:space:]]*|*:*) echo "MKXP_BUILD_ROOT must not contain spaces or ':': $SAFE_BUILD_ROOT" >&2; exit 64 ;;
esac
SHARED_CORE_ROOT="$SAFE_BUILD_ROOT/shared-core"
SOURCE_STAMP_SCRIPT="$ROOT_DIR/Scripts/mkxp_source_stamp.sh"
DEFAULT_VARIANTS=(ruby18 ruby19 ruby30)
SOUNDFONT_CACHE_DIR="$SAFE_BUILD_ROOT/assets"
SOUNDFONT_COMMIT="684543d5e5efaef08d02be50dcda8d552478fa60"
SOUNDFONT_URL="https://raw.githubusercontent.com/mrbumpy409/GeneralUser-GS/$SOUNDFONT_COMMIT/GeneralUser-GS.sf2"
SOUNDFONT_SHA256="9575028c7a1f589f5770fccc8cff2734566af40cd26ed836944e9a5152688cfe"
SOUNDFONT_NAME="soundfont.sf2"
SIGNING_MODE="${MKXP_SIGNING_MODE:-dev}"
SIGNING_IDENTITY="${MKXP_SIGNING_IDENTITY:--}"
BUILD_CONFIGURATION="${MKXP_BUILD_CONFIGURATION:-Debug}"
VARIANT_ARGS=()
REUSE_BUILD_PRODUCTS=0

usage() {
  cat >&2 <<USAGE
Usage: $0 [--signing-mode dev|release] [--signing-identity IDENTITY]
          [--configuration Debug|Release] [--reuse-build-products]
          [all|ruby18 ruby19 ruby30]

MKXP_MACOS_DEPLOYMENT_TARGET overrides the helper deployment target (default:
14.0, matching the host app). The selected Xcode SDK must support that target.

Development builds use an ad hoc signature by default. Release mode requires
a non-ad-hoc Developer ID identity and defaults to the Release configuration.
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --signing-mode)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      SIGNING_MODE="$2"
      shift 2
      ;;
    --signing-identity)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      SIGNING_IDENTITY="$2"
      shift 2
      ;;
    --configuration)
      [[ $# -ge 2 ]] || { usage; exit 1; }
      BUILD_CONFIGURATION="$2"
      shift 2
      ;;
    --reuse-build-products)
      REUSE_BUILD_PRODUCTS=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      VARIANT_ARGS+=("$1")
      shift
      ;;
  esac
done

case "$SIGNING_MODE" in
  dev) ;;
  release)
    if [[ "$SIGNING_IDENTITY" == "-" || -z "$SIGNING_IDENTITY" ]]; then
      echo "Release signing requires --signing-identity with a Developer ID Application identity." >&2
      exit 1
    fi
    if [[ "$SIGNING_IDENTITY" != "Developer ID Application:"* ]]; then
      echo "Release signing identity must start with 'Developer ID Application:': $SIGNING_IDENTITY" >&2
      exit 1
    fi
    if [[ "$BUILD_CONFIGURATION" == "Debug" && -z "${MKXP_BUILD_CONFIGURATION:-}" ]]; then
      BUILD_CONFIGURATION="Release"
    fi
    ;;
  *)
    echo "Unsupported signing mode: $SIGNING_MODE" >&2
    exit 1
    ;;
esac

case "$BUILD_CONFIGURATION" in
  Debug|Release) ;;
  *) echo "Unsupported build configuration: $BUILD_CONFIGURATION" >&2; exit 1 ;;
esac

if [[ "${#VARIANT_ARGS[@]}" -eq 0 || "${VARIANT_ARGS[0]:-}" == "all" ]]; then
  VARIANTS=("${DEFAULT_VARIANTS[@]}")
else
  VARIANTS=("${VARIANT_ARGS[@]}")
fi

require_tool() {
  if ! command -v "$1" >/dev/null 2>&1; then
    echo "Required tool not found: $1" >&2
    exit 1
  fi
}

require_tool rsync
require_tool ruby
require_tool xcodebuild
require_tool install_name_tool
require_tool clang
require_tool libtool
require_tool plutil
require_tool nm
require_tool otool
require_tool curl
require_tool codesign
require_tool file
require_tool lipo

resolve_branch() {
  case "$1" in
    ruby18) echo "ruby_1_8_7" ;;
    ruby19) echo "ruby_1_9_3" ;;
    ruby30) echo "mkxp-z-3.1.3" ;;
    *)
      echo "Unsupported variant: $1" >&2
      exit 1
      ;;
  esac
}

resolve_requested_runtime() {
  case "$1" in
    ruby18) echo "1.8.7" ;;
    ruby19) echo "1.9.3" ;;
    ruby30) echo "3.0-compat" ;;
    *)
      echo "Unsupported variant: $1" >&2
      exit 1
      ;;
  esac
}

resolve_embedded_ruby_dylib() {
  case "$1" in
    ruby18) echo "libruby.1.8.7.dylib" ;;
    ruby19) echo "libruby.1.9.1.dylib" ;;
    ruby30) echo "libruby.3.1.dylib" ;;
    *)
      echo "Unsupported variant: $1" >&2
      exit 1
      ;;
  esac
}

resolve_source_stamp() {
  "$SOURCE_STAMP_SCRIPT" "$UPSTREAM_DIR"
}

prepare_source_snapshot() {
  local source_stamp="$1"
  local snapshot="$SAFE_BUILD_ROOT/sources/$source_stamp"
  local snapshot_stamp

  mkdir -p "$SAFE_BUILD_ROOT/sources"
  rm -rf "$snapshot"
  mkdir -p "$snapshot"
  rsync -a --delete --exclude ".git" --exclude "build" \
    --exclude "DerivedData" --exclude ".DS_Store" "$UPSTREAM_DIR/" "$snapshot/"

  snapshot_stamp="$("$SOURCE_STAMP_SCRIPT" "$snapshot")"
  if [[ "$snapshot_stamp" != "$source_stamp" ]]; then
    echo "mkxp-z source changed while creating the build snapshot." >&2
    echo "expected=$source_stamp actual=$snapshot_stamp" >&2
    exit 1
  fi

  echo "$snapshot"
}

copy_upstream() {
  local variant="$1"
  local snapshot="$2"
  local source_stamp="$3"
  local workspace="$SAFE_BUILD_ROOT/$variant/workspace"
  mkdir -p "$SAFE_BUILD_ROOT/$variant"
  rm -rf "$workspace"
  rsync -a --delete "$snapshot/" "$workspace/"
  printf '%s\n' "$source_stamp" > "$SAFE_BUILD_ROOT/$variant/source-stamp"
  echo "$workspace"
}

list_macho_files() {
  local root="$1"
  local candidate
  while IFS= read -r candidate; do
    if file -b "$candidate" 2>/dev/null | grep -q 'Mach-O'; then
      printf '%s\n' "$candidate"
    fi
  done < <(find "$root" -type f -print)
}

replace_literal_in_file() {
  local file="$1"
  local needle="$2"
  local replacement="$3"

  ruby -e '
    path, needle, replacement = ARGV
    content = File.read(path)
    unless content.include?(needle)
      warn "needle not found in #{path}: #{needle}"
      exit 1
    end
    File.write(path, content.gsub(needle, replacement))
  ' "$file" "$needle" "$replacement"
}

patch_ruby_branch() {
  local workspace="$1"
  local branch="$2"
  local variant="$3"
  local common_make="$workspace/macos/Dependencies/common.make"
  local arm_make="$workspace/macos/Dependencies/arm64.make"

  perl -0pi -e "s/mkxp-z-3\\.1\\.3/$branch/g" "$common_make"
  perl -0pi -e 's/-DSDL2IMAGE_JXL=yes \\\n/-DSDL2IMAGE_JXL=no \\\n/' "$common_make"
  perl -0pi -e 's/-DSDL2IMAGE_JXL_SHARED=no \\\n//' "$common_make"
  replace_literal_in_file "$common_make" \
    $'$(CLONE) $(GITHUB)/mkxp-z/SDL_image $(DOWNLOADS)/sdl2_image -b mkxp-z; \\\n\tcd $(DOWNLOADS)/sdl2_image; \\\n\t./external/download.sh' \
    '$(CLONE) $(GITHUB)/mkxp-z/SDL_image $(DOWNLOADS)/sdl2_image -b mkxp-z'

  if [[ "$variant" == "ruby30" ]]; then
    return 0
  fi

  perl -0pi -e 's/^HOST := aarch64-apple-darwin$/HOST := arm-apple-darwin/m' "$arm_make"
  perl -0pi -e 's/^RBUILD := aarch64-apple-darwin$/RBUILD := arm-apple-darwin/m' "$common_make"

  replace_literal_in_file "$common_make" \
    '$(DOWNLOADS)/ruby/configure: $(DOWNLOADS)/ruby/configure.ac' \
    '$(DOWNLOADS)/ruby/configure: $(DOWNLOADS)/ruby/configure.in'
  replace_literal_in_file "$common_make" \
    '$(DOWNLOADS)/ruby/configure.ac:' \
    '$(DOWNLOADS)/ruby/configure.in:'
  replace_literal_in_file "$common_make" \
    'cd $(DOWNLOADS)/ruby; autoreconf -i' \
    'cd $(DOWNLOADS)/ruby; autoconf'
  replace_literal_in_file "$common_make" \
    "sed -i '' '/: \$\${PRELOADENV=DYLD_INSERT_LIBRARIES}/g' \$(DOWNLOADS)/ruby/configure.ac" \
    $'sed -i \'\' \'/: $${PRELOADENV=DYLD_INSERT_LIBRARIES}/g\' $(DOWNLOADS)/ruby/configure.in\n\tperl -0pi -e \'s@/\\\\* public domain rewrite of finite\\\\(3\\\\) \\\\*/\\\\n@/* public domain rewrite of finite(3) */\\\\n\\\\n#include <math.h>\\\\n@\' $(DOWNLOADS)/ruby/missing/finite.c'
  if [[ "$variant" == "ruby18" ]]; then
    replace_literal_in_file "$common_make" \
      'export CFLAGS="-std=gnu99 -flto=full -DRUBY_FUNCTION_NAME_STRING=__func__ $$CFLAGS"; \' \
      'export CFLAGS="-std=gnu89 -Wno-int-conversion -Wno-incompatible-function-pointer-types -Wno-implicit-function-declaration -flto=full -DRUBY_FUNCTION_NAME_STRING=__FUNCTION__ $$CFLAGS"; \'
  else
    replace_literal_in_file "$common_make" \
      'export CFLAGS="-std=gnu99 -flto=full -DRUBY_FUNCTION_NAME_STRING=__func__ $$CFLAGS"; \' \
      'export CFLAGS="-std=gnu99 -Wno-implicit-function-declaration -Wno-deprecated-non-prototype -Wno-compound-token-split-by-macro -Wno-shift-negative-value -Wno-void-pointer-to-enum-cast -Wno-sizeof-array-div -flto=full -DRUBY_FUNCTION_NAME_STRING=__func__ $$CFLAGS"; \'
  fi
  replace_literal_in_file "$common_make" \
    'export LDFLAGS="-flto=full $$LDFLAGS"; \' \
    'export LDFLAGS="-flto=full $$LDFLAGS -lobjc"; \'
  if [[ "$variant" == "ruby18" ]]; then
    replace_literal_in_file "$common_make" \
      './configure $(CONFIGURE_ARGS) $(RUBY_CONFIGURE_ARGS) $(RUBY_FLAGS)' \
      $'./configure $(CONFIGURE_ARGS) $(RUBY_CONFIGURE_ARGS) $(RUBY_FLAGS)\n\tperl -0pi -e \'s/^SOLIBS =\\s*$$/SOLIBS = -lobjc/m\' $(DOWNLOADS)/ruby/Makefile'
  else
    replace_literal_in_file "$common_make" \
      './configure $(CONFIGURE_ARGS) $(RUBY_CONFIGURE_ARGS) $(RUBY_FLAGS)' \
      $'./configure $(CONFIGURE_ARGS) $(RUBY_CONFIGURE_ARGS) $(RUBY_FLAGS)\n\tperl -0pi -e \'s/^SOLIBS =\\s*$$/SOLIBS = -lobjc/m\' $(DOWNLOADS)/ruby/Makefile'
  fi
  if [[ "$variant" == "ruby19" ]]; then
    replace_literal_in_file "$common_make" \
      '--with-out-ext=fiddle,gdbm,openssl,win32ole,win32' \
      '--with-out-ext=fiddle,gdbm,openssl,psych,readline,tk,tk/tkutil,win32ole,win32'
  fi
  replace_literal_in_file "$common_make" \
    'install_name_tool -id @rpath/libruby.3.1.dylib $(LIBDIR)/libruby.3.1.dylib' \
    "ruby_dylib=\$\$(find \$(LIBDIR) -maxdepth 1 -type f -name 'libruby*.dylib' -print -quit); if test -n \"\$\$ruby_dylib\"; then install_name_tool -id @rpath/\$\$(basename \"\$\$ruby_dylib\") \"\$\$ruby_dylib\"; fi"
  replace_literal_in_file "$common_make" \
    '$(CONFIGURE) --with-ogg=$(BUILD_PREFIX) --enable-shared=false --enable-static=true --disable-examples' \
    '$(CONFIGURE) --with-ogg=$(BUILD_PREFIX) --enable-shared=false --enable-static=true --disable-examples --disable-asm'

  if [[ "$variant" == "ruby18" ]]; then
    perl -0pi -e 's/^\s*--with-out-ext=fiddle,gdbm,openssl,win32ole,win32 \\\n//m' "$common_make"
    perl -0pi -e 's/^\s*--disable-rubygems \\\n//m' "$common_make"
    replace_literal_in_file "$common_make" \
      $'cd $(DOWNLOADS)/ruby; \\\n\t$(CONFIGURE_ENV) make -j$(NPROC); $(CONFIGURE_ENV) make install' \
      $'cd $(DOWNLOADS)/ruby; \\\n\tCONFIGURE_ARGS="--without-curses --without-dbm --without-gdbm --without-openssl --without-readline --without-sdbm --without-tcltklib --without-tk --without-tk/tkutil --without-win32ole" $(CONFIGURE_ENV) make -j$(NPROC); CONFIGURE_ARGS="--without-curses --without-dbm --without-gdbm --without-openssl --without-readline --without-sdbm --without-tcltklib --without-tk --without-tk/tkutil --without-win32ole" $(CONFIGURE_ENV) make install'
    ruby -e '
      path = ARGV.fetch(0)
      content = File.read(path)
      setup_line = "\tprintf '\''%s\\\\n'\'' '\''option nodynamic'\'' '\''Win32API'\'' '\''bigdecimal'\'' '\''digest'\'' '\''digest/md5'\'' '\''digest/rmd160'\'' '\''digest/sha1'\'' '\''digest/sha2'\'' '\''dl'\'' '\''enumerator'\'' '\''etc'\'' '\''fcntl'\'' '\''iconv'\'' '\''io/wait'\'' '\''nkf'\'' '\''racc/cparse'\'' '\''socket'\'' '\''stringio'\'' '\''strscan'\'' '\''syck'\'' '\''thread'\'' '\''zlib'\'' > $(DOWNLOADS)/ruby/ext/Setup"
      exit 0 if content.include?(setup_line)

      anchor = %q{$(DOWNLOADS)/ruby/missing/finite.c}
      index = content.index(anchor)
      unless index
        warn "unable to locate finite.c patch in #{path}"
        exit 1
      end

      line_end = content.index("\n", index)
      unless line_end
        warn "unterminated finite.c patch line in #{path}"
        exit 1
      end

      insertion = "\n#{setup_line}"
      content.insert(line_end + 1, insertion)
      File.write(path, content)
    ' "$common_make"
  fi
}

remove_ruby_cache_entries() {
  local dependencies_root="$1"
  local host_dir="$dependencies_root/downloads"
  local bin_dir="$dependencies_root/build-macosx-arm64/bin"
  local man_dir="$dependencies_root/build-macosx-arm64/share/man/man1"

  rm -rf "$host_dir"/*/ruby
  rm -f "$bin_dir"/bundle \
        "$bin_dir"/bundler \
        "$bin_dir"/erb \
        "$bin_dir"/gem \
        "$bin_dir"/irb \
        "$bin_dir"/racc \
        "$bin_dir"/rake \
        "$bin_dir"/rbs \
        "$bin_dir"/rdbg \
        "$bin_dir"/rdoc \
        "$bin_dir"/ri \
        "$bin_dir"/ruby \
        "$bin_dir"/ruby* \
        "$bin_dir"/typeprof
  rm -rf "$dependencies_root/build-macosx-arm64/include/ruby-"*
  rm -rf "$dependencies_root/build-macosx-arm64/lib/ruby"
  rm -f "$dependencies_root/build-macosx-arm64/lib/libruby"*.dylib
  rm -f "$dependencies_root/build-macosx-arm64/lib/ruby"*.a
  rm -f "$dependencies_root/build-macosx-arm64/lib/pkgconfig/ruby-"*.pc
  rm -rf "$dependencies_root/build-macosx-arm64/share/ri"
  rm -f "$man_dir"/erb.1 \
        "$man_dir"/gem.1 \
        "$man_dir"/irb.1 \
        "$man_dir"/racc.1 \
        "$man_dir"/rake.1 \
        "$man_dir"/rbs.1 \
        "$man_dir"/rdbg.1 \
        "$man_dir"/rdoc.1 \
        "$man_dir"/ri.1 \
        "$man_dir"/ruby.1 \
        "$man_dir"/bundle.1 \
        "$man_dir"/bundler.1 \
        "$man_dir"/typeprof.1
}

resolve_seed_dependencies_root() {
  if [[ -d "$SHARED_CORE_ROOT/build-macosx-arm64" ]]; then
    echo "$SHARED_CORE_ROOT"
    return 0
  fi

  local ruby30_dependencies="$SAFE_BUILD_ROOT/ruby30/workspace/macos/Dependencies"
  if [[ -d "$ruby30_dependencies/build-macosx-arm64" ]]; then
    echo "$ruby30_dependencies"
    return 0
  fi

  return 1
}

seed_shared_core_cache() {
  local workspace="$1"
  local dependencies_root="$workspace/macos/Dependencies"
  local seed_root

  if ! seed_root="$(resolve_seed_dependencies_root)"; then
    return 0
  fi

  mkdir -p "$dependencies_root/downloads" "$dependencies_root/build-macosx-arm64"
  rsync -a "$seed_root/downloads/" "$dependencies_root/downloads/"
  rsync -a "$seed_root/build-macosx-arm64/" "$dependencies_root/build-macosx-arm64/"
  remove_ruby_cache_entries "$dependencies_root"
}

# HTTPS goes through the system TLS (src/net/net-apple.mm); nothing in the
# helpers may link OpenSSL. An older shared cache can still hold its archives
# and headers, which Ruby's extension configuration would pick up.
strip_openssl_from_dependencies() {
  local install_root="$1/macos/Dependencies/build-macosx-arm64"
  rm -rf "$install_root/include/openssl" \
         "$install_root/lib/engines-3" \
         "$install_root/lib/ossl-modules"
  rm -f "$install_root/lib/libssl.a" \
        "$install_root/lib/libcrypto.a" \
        "$install_root/lib/pkgconfig/openssl.pc" \
        "$install_root/lib/pkgconfig/libssl.pc" \
        "$install_root/lib/pkgconfig/libcrypto.pc" \
        "$install_root/bin/openssl" \
        "$install_root/bin/c_rehash"
}

validate_artifact_without_openssl() {
  local destination="$1"
  local binary
  while IFS= read -r binary; do
    if nm -a "$binary" 2>/dev/null | grep -Eq ' _(OPENSSL_[A-Za-z_]+|SSL_CTX_new|SSL_new|EVP_[A-Za-z_]+|Init_openssl)$'; then
      echo "OpenSSL symbols found in helper binary: $binary" >&2
      exit 1
    fi
    if otool -L "$binary" 2>/dev/null | grep -Eq 'lib(ssl|crypto)[.0-9]*\.dylib'; then
      echo "Helper binary links an OpenSSL library: $binary" >&2
      exit 1
    fi
  done < <(list_macho_files "$destination/Contents")
}

refresh_shared_core_cache() {
  local workspace="$1"
  local dependencies_root="$workspace/macos/Dependencies"

  mkdir -p "$SHARED_CORE_ROOT"
  rsync -a --delete "$dependencies_root/downloads/" "$SHARED_CORE_ROOT/downloads/"
  rsync -a --delete "$dependencies_root/build-macosx-arm64/" "$SHARED_CORE_ROOT/build-macosx-arm64/"
  remove_ruby_cache_entries "$SHARED_CORE_ROOT"
}

build_variant_dependencies() {
  local workspace="$1"
  (
    cd "$workspace/macos/Dependencies"
    make deps-core ruby -f arm64.make
  )
}

resolve_ruby18_source_root() {
  local workspace="$1"
  echo "$workspace/macos/Dependencies/downloads/arm-apple-darwin/ruby"
}

resolve_ruby18_install_root() {
  local workspace="$1"
  echo "$workspace/macos/Dependencies/build-macosx-arm64"
}

patch_ruby18_extinit_for_zlib() {
  local workspace="$1"
  local ruby_root
  local extinit
  local rbconfig

  ruby_root="$(resolve_ruby18_source_root "$workspace")"
  extinit="$ruby_root/ext/extinit.c"
  rbconfig="$ruby_root/rbconfig.rb"

  if [[ ! -f "$extinit" ]]; then
    echo "ruby18 extinit.c not found: $extinit" >&2
    exit 1
  fi

  if [[ ! -f "$rbconfig" ]]; then
    echo "ruby18 rbconfig.rb not found: $rbconfig" >&2
    exit 1
  fi

  ruby -e '
    path = ARGV.fetch(0)
    rbconfig = ARGV.fetch(1)
    content = File.read(path)
    dlex_match = File.read(rbconfig).match(/CONFIG\["DLEXT"\]\s*=\s*"([^"]+)"/)
    unless dlex_match
      warn "unable to resolve DLEXT from #{rbconfig}"
      exit 1
    end
    dlext = dlex_match[1]

    content.gsub!(/"([^"]+)\.so"/, %Q{"\\1.#{dlext}"})

    unless content.include?("void Init_ext _((void))")
      warn "unable to locate Init_ext in #{path}"
      exit 1
    end

    registration = %Q{    init(Init_zlib, "zlib.#{dlext}");}
    unless content.include?(registration)
      content.sub!(/\n}\s*\z/, "\n#{registration}\n}\n")
    end

    File.write(path, content)
  ' "$extinit" "$rbconfig"
}

rebuild_ruby18_with_zlib_registration() {
  local workspace="$1"
  local ruby_root
  local configure_args
  local dylib_target

  ruby_root="$(resolve_ruby18_source_root "$workspace")"
  configure_args="--without-curses --without-dbm --without-gdbm --without-openssl --without-readline --without-sdbm --without-tcltklib --without-tk --without-tk/tkutil --without-win32ole"
  dylib_target="libruby.1.8.7.dylib"

  if [[ ! -f "$ruby_root/Makefile" ]]; then
    echo "ruby18 Makefile not found: $ruby_root/Makefile" >&2
    exit 1
  fi

  (
    cd "$ruby_root"
    rm -f ext/extinit.o "$dylib_target" ruby
    CONFIGURE_ARGS="$configure_args" make ext/extinit.o "$dylib_target" ruby
    CONFIGURE_ARGS="$configure_args" make install
  )
}

validate_ruby18_zlib_registration() {
  local workspace="$1"
  local ruby_root
  local install_root
  local extinit
  local dylib
  local rbconfig
  local dlext

  ruby_root="$(resolve_ruby18_source_root "$workspace")"
  install_root="$(resolve_ruby18_install_root "$workspace")"
  extinit="$ruby_root/ext/extinit.c"
  rbconfig="$ruby_root/rbconfig.rb"
  dylib="$(find "$install_root/lib" -maxdepth 1 -type f -name 'libruby*.dylib' -print -quit)"

  if [[ ! -f "$extinit" ]]; then
    echo "ruby18 extinit.c not found: $extinit" >&2
    exit 1
  fi

  if [[ ! -f "$rbconfig" ]]; then
    echo "ruby18 rbconfig.rb not found: $rbconfig" >&2
    exit 1
  fi

  dlext="$(ruby -e 'rbconfig = ARGV.fetch(0); match = File.read(rbconfig).match(/CONFIG\["DLEXT"\]\s*=\s*"([^"]+)"/); abort("missing DLEXT in #{rbconfig}") unless match; puts match[1]' "$rbconfig")"

  if ! grep -Fq "init(Init_zlib, \"zlib.${dlext}\");" "$extinit"; then
    echo "ruby18 extinit.c does not register Init_zlib" >&2
    exit 1
  fi

  if [[ -z "$dylib" ]]; then
    echo "ruby18 dylib not found under $install_root/lib" >&2
    exit 1
  fi

  if ! nm -gU "$dylib" | awk '/_Init_zlib/ { found = 1 } END { exit found ? 0 : 1 }'; then
    echo "ruby18 dylib does not export Init_zlib" >&2
    exit 1
  fi
}

resolve_classic_ruby_source_root() {
  local workspace="$1"
  echo "$workspace/macos/Dependencies/downloads/arm-apple-darwin/ruby"
}

# RGSS3 (VX Ace) ships Zlib in its runtime. Ruby 1.9 builds it only as a
# loadable extension, which the helper cannot load, so link the compiled
# extension into the shared library; the engine calls Init_zlib itself.
rebuild_ruby19_with_zlib() {
  local workspace="$1"
  local ruby_root
  ruby_root="$(resolve_classic_ruby_source_root "$workspace")"
  if [[ ! -f "$ruby_root/ext/zlib/zlib.o" ]]; then
    echo "ruby19 zlib extension object not found: $ruby_root/ext/zlib/zlib.o" >&2
    exit 1
  fi
  (
    cd "$ruby_root"
    rm -f libruby.1.9.1.dylib
    make libruby.1.9.1.dylib DLDOBJS="dmyext.o ext/zlib/zlib.o" SOLIBS="-lobjc -lz"
    make install
  )
}

validate_ruby19_zlib() {
  local workspace="$1"
  local dylib
  dylib="$(find "$workspace/macos/Dependencies/build-macosx-arm64/lib" -maxdepth 1 -type f -name 'libruby*.dylib' -print -quit)"
  if [[ -z "$dylib" ]]; then
    echo "ruby19 dylib not found" >&2
    exit 1
  fi
  if ! nm -gU "$dylib" | awk '/ _Init_zlib$/ { found = 1 } END { exit found ? 0 : 1 }'; then
    echo "ruby19 dylib does not export Init_zlib" >&2
    exit 1
  fi
}

ensure_optional_stub_archives() {
  local workspace="$1"
  local dependencies_root="$workspace/macos/Dependencies"
  local libdir="$dependencies_root/build-macosx-arm64/lib"
  local stub_root="$dependencies_root/.stub-archives"
  local source="$stub_root/stub.c"
  local object="$stub_root/stub.o"

  mkdir -p "$libdir" "$stub_root"

  cat > "$source" <<'EOF'
int mkxp_z_optional_dependency_stub(void) {
  return 0;
}
EOF

  clang -arch arm64 -c "$source" -o "$object"

  for archive_name in \
    libjxl_dec.a \
    libbrotlidec-static.a \
    libbrotlicommon-static.a \
    libhwy.a
  do
    if [[ -f "$libdir/$archive_name" ]]; then
      continue
    fi

    rm -f "$libdir/$archive_name"
    libtool -static -o "$libdir/$archive_name" "$object"
  done
}

normalize_ruby_layout() {
  local workspace="$1"
  local libdir="$workspace/macos/Dependencies/build-macosx-arm64/lib"
  local incdir="$workspace/macos/Dependencies/build-macosx-arm64/include"
  local ruby_dir="$libdir/ruby"
  local ruby_src="$workspace/macos/Dependencies/downloads/arm-apple-darwin/ruby"
  local dylib
  local stdlib_dir
  local include_dir
  local actual_arch_dir
  local expected_dylib="$libdir/libruby.3.1.dylib"
  local expected_stdlib="$ruby_dir/3.1.0"
  local expected_include_root="$incdir/ruby-3.1.0"
  local expected_arch_dir="$expected_include_root/arm64-darwin"

  dylib="$(find "$libdir" -maxdepth 1 -type f -name 'libruby*.dylib' -print -quit)"
  if [[ -z "$dylib" ]]; then
    echo "Ruby dylib not found in $libdir" >&2
    exit 1
  fi

  install_name_tool -id "@rpath/$(basename "$expected_dylib")" "$dylib" || true
  if [[ "$dylib" != "$expected_dylib" ]]; then
    cp -f "$dylib" "$expected_dylib"
    install_name_tool -id "@rpath/$(basename "$expected_dylib")" "$expected_dylib" || true
  fi

  stdlib_dir="$(find "$ruby_dir" -mindepth 1 -maxdepth 1 -type d -print -quit)"
  if [[ -z "$stdlib_dir" ]]; then
    echo "Ruby stdlib dir not found in $ruby_dir" >&2
    exit 1
  fi
  if [[ "$stdlib_dir" != "$expected_stdlib" ]]; then
    rm -rf "$expected_stdlib"
    ditto "$stdlib_dir" "$expected_stdlib"
  fi

  include_dir="$(find "$incdir" -mindepth 1 -maxdepth 1 -type d -name 'ruby-*' -print -quit)"
  if [[ -n "$include_dir" ]]; then
    if [[ "$include_dir" != "$expected_include_root" ]]; then
      rm -rf "$expected_include_root"
      ditto "$include_dir" "$expected_include_root"
    fi
  else
    if [[ ! -d "$ruby_src" ]]; then
      echo "Ruby source dir not found for header synthesis: $ruby_src" >&2
      exit 1
    fi

    rm -rf "$expected_include_root"
    mkdir -p "$expected_include_root"
    find "$ruby_src" -maxdepth 1 -type f -name '*.h' -exec cp {} "$expected_include_root/" \;
  fi

  actual_arch_dir="$(find "$expected_include_root" -mindepth 1 -maxdepth 1 -type d -print -quit)"
  if [[ -n "$actual_arch_dir" && "$actual_arch_dir" != "$expected_arch_dir" ]]; then
    rm -rf "$expected_arch_dir"
    ditto "$actual_arch_dir" "$expected_arch_dir"
  fi

  mkdir -p "$expected_include_root/ruby"
  if [[ -f "$ruby_src/version.h" && ! -f "$expected_include_root/ruby/version.h" ]]; then
    cp -f "$ruby_src/version.h" "$expected_include_root/ruby/version.h"
  fi

  if [[ -f "$ruby_src/version.h" && ! -f "$expected_include_root/version.h" ]]; then
    cp -f "$ruby_src/version.h" "$expected_include_root/version.h"
  fi

  if [[ -f "$ruby_src/revision.h" ]]; then
    cp -f "$ruby_src/revision.h" "$expected_include_root/ruby/revision.h"
    cp -f "$ruby_src/revision.h" "$expected_include_root/revision.h"
  fi

  for compatibility_arch in arm64-darwin universal-darwin x86_64-darwin; do
    mkdir -p "$expected_include_root/$compatibility_arch"
    if [[ -n "$actual_arch_dir" && -f "$actual_arch_dir/config.h" ]]; then
      cp -f "$actual_arch_dir/config.h" "$expected_include_root/$compatibility_arch/config.h"
    elif [[ -f "$ruby_src/config.h" ]]; then
      cp -f "$ruby_src/config.h" "$expected_include_root/$compatibility_arch/config.h"
    fi
  done

  ln -sfn "build-macosx-arm64" "$workspace/macos/Dependencies/build-macosx-universal"
  ln -sfn "build-macosx-arm64" "$workspace/macos/Dependencies/build-macosx-x86_64"
}

build_helper_app() {
  local workspace="$1"
  local variant="$2"
  local derived="$SAFE_BUILD_ROOT/$variant/DerivedData"
  (
    cd "$workspace/macos"
    xcodebuild \
      -project mkxp-z.xcodeproj \
      -scheme Universal \
      -configuration "$BUILD_CONFIGURATION" \
      -derivedDataPath "$derived" \
      ARCHS=arm64 \
      ONLY_ACTIVE_ARCH=YES \
      BUILD_ARCH=arm64 \
      MACOSX_DEPLOYMENT_TARGET="${MKXP_MACOS_DEPLOYMENT_TARGET:-14.0}" \
      CODE_SIGNING_ALLOWED=NO \
      CODE_SIGNING_REQUIRED=NO \
      build
  )
}

copy_artifact() {
  local workspace="$1"
  local variant="$2"
  local branch="$3"
  local requested_runtime="$4"
  local source_stamp="$5"
  local derived="$SAFE_BUILD_ROOT/$variant/DerivedData"
  local app_path
  local old_executable
  local executable_name="mkxp-z-arm64"
  local destination="$ARTIFACT_ROOT/$variant/mkxp-z.app"
  local metadata="$ARTIFACT_ROOT/$variant/metadata.json"

  app_path="$(find "$derived/Build/Products/$BUILD_CONFIGURATION" -maxdepth 1 -type d -name '*.app' -print -quit)"
  if [[ -z "$app_path" ]]; then
    echo "Built mkxp-z app not found for $variant" >&2
    exit 1
  fi

  mkdir -p "$ARTIFACT_ROOT/$variant"
  rm -rf "$destination"
  ditto "$app_path" "$destination"

  win32_wrapper_source="$ROOT_DIR/ThirdParty/mkxp-z/scripts/preload/win32_wrap.rb"
  win32_wrapper_destination="$destination/Contents/Resources/preload/win32_wrap.rb"
  if [[ ! -s "$win32_wrapper_source" ]]; then
    echo "Deterministic Win32 DLL constant mapper not found: $win32_wrapper_source" >&2
    exit 1
  fi
  mkdir -p "$(dirname "$win32_wrapper_destination")"
  cp "$win32_wrapper_source" "$win32_wrapper_destination"

  old_executable="$(find "$destination/Contents/MacOS" -maxdepth 1 -type f -print -quit)"
  if [[ -z "$old_executable" ]]; then
    echo "Built mkxp-z executable not found for $variant" >&2
    exit 1
  fi
  if [[ "$(basename "$old_executable")" != "$executable_name" ]]; then
    mv "$old_executable" "$destination/Contents/MacOS/$executable_name"
  fi
  chmod 755 "$destination/Contents/MacOS/$executable_name"
  plutil -replace CFBundleExecutable -string "$executable_name" "$destination/Contents/Info.plist"

  normalize_artifact_architectures "$destination"
  normalize_artifact_ruby_dylib "$destination" "$variant"
  validate_artifact_ruby_dylib "$destination" "$variant"

  ruby -rjson -e '
    path, variant, runtime, branch, stamp, executable, ruby_dylib,
      configuration, signing_mode = ARGV
    payload = {
      "schemaVersion" => 3,
      "variant" => variant,
      "requestedRuntime" => runtime,
      "rubyBranch" => branch,
      "sourceStamp" => stamp,
      "architecture" => "arm64",
      "actualExecutable" => executable,
      "embeddedRubyDylib" => ruby_dylib,
      "buildConfiguration" => configuration,
      "signingMode" => signing_mode,
      "capabilities" => [
        "discord_offline_v2",
        "win32_constant_mapper_v2",
        "realidea_savestate_v1",
        "realidea_audio_utilities_byte_index_v1",
        "realidea_audio_utilities_byte_read_v2",
        "realidea_optional_attribute_rescue_v1",
        "realidea_file_mixin_byte_readers_v1",
        "audio_quality_policy_v1",
        "runtime_time_scale_v1",
        "audio_turbo_mute_v1",
        "runtime_config_attestation_v1",
        "game_online_network_v1"
      ]
    }
    File.write(path, JSON.pretty_generate(payload) + "\n")
  ' "$metadata" "$variant" "$requested_runtime" "$branch" "$source_stamp" \
    "$executable_name" "$(resolve_embedded_ruby_dylib "$variant")" \
    "$BUILD_CONFIGURATION" "$SIGNING_MODE"
}

normalize_artifact_architectures() {
  local destination="$1"
  local binary
  local archs
  local thinned
  local permissions

  while IFS= read -r binary; do
    if ! file -b "$binary" 2>/dev/null | grep -q 'Mach-O'; then
      continue
    fi
    archs="$(lipo -archs "$binary")"
    if [[ "$archs" != *"arm64"* ]]; then
      echo "Bundled Mach-O is missing arm64: $binary archs=[$archs]" >&2
      exit 1
    fi
    if [[ "$archs" != "arm64" ]]; then
      thinned="$binary.arm64-thin"
      permissions="$(stat -f '%Lp' "$binary")"
      lipo "$binary" -thin arm64 -output "$thinned"
      chmod "$permissions" "$thinned"
      mv "$thinned" "$binary"
    fi
  done < <(find "$destination/Contents" -type f -print)
}

normalize_artifact_ruby_dylib() {
  local destination="$1"
  local variant="$2"
  local frameworks_dir="$destination/Contents/Frameworks"
  local expected_name expected_path current_path current_name

  expected_name="$(resolve_embedded_ruby_dylib "$variant")"
  expected_path="$frameworks_dir/$expected_name"
  current_path="$(find "$frameworks_dir" -maxdepth 1 -type f -name 'libruby*.dylib' -print -quit)"
  if [[ -z "$current_path" ]]; then
    echo "Embedded Ruby dylib not found for $variant" >&2
    exit 1
  fi

  current_name="$(basename "$current_path")"
  if [[ "$current_path" != "$expected_path" ]]; then
    rm -f "$expected_path"
    mv "$current_path" "$expected_path"
  fi

  install_name_tool -id "@rpath/$expected_name" "$expected_path"

  while IFS= read -r binary; do
    if otool -L "$binary" 2>/dev/null | grep -q "@rpath/$current_name"; then
      install_name_tool -change "@rpath/$current_name" "@rpath/$expected_name" "$binary" || true
    fi
    if [[ "$expected_name" != "libruby.3.1.dylib" ]] && otool -L "$binary" 2>/dev/null | grep -q '@rpath/libruby.3.1.dylib'; then
      install_name_tool -change '@rpath/libruby.3.1.dylib' "@rpath/$expected_name" "$binary" || true
    fi
  done < <(find "$destination/Contents" -type f \( -perm -111 -o -name '*.dylib' -o -name '*.bundle' \))

  find "$frameworks_dir" -maxdepth 1 -type f -name 'libruby*.dylib' ! -name "$expected_name" -delete
}

validate_artifact_ruby_dylib() {
  local destination="$1"
  local variant="$2"
  local expected_name expected_path executable dependencies

  expected_name="$(resolve_embedded_ruby_dylib "$variant")"
  expected_path="$destination/Contents/Frameworks/$expected_name"
  executable="$(find "$destination/Contents/MacOS" -type f -print -quit)"

  if [[ ! -f "$expected_path" ]]; then
    echo "Expected embedded Ruby dylib missing for $variant: $expected_name" >&2
    exit 1
  fi

  if find "$destination/Contents/Frameworks" -maxdepth 1 -type f -name 'libruby*.dylib' ! -name "$expected_name" | grep -q .; then
    echo "Unexpected extra Ruby dylib(s) remain in the artifact for $variant" >&2
    exit 1
  fi

  if [[ -z "$executable" ]]; then
    echo "Executable not found for $variant" >&2
    exit 1
  fi

  dependencies="$(otool -L "$executable")"
  if ! grep -q "@rpath/$expected_name" <<<"$dependencies"; then
    echo "Executable for $variant does not link against $expected_name" >&2
    exit 1
  fi

  if [[ "$variant" != "ruby30" ]] && grep -q '@rpath/libruby.3.1.dylib' <<<"$dependencies"; then
    echo "Classic variant $variant still links against libruby.3.1.dylib" >&2
    exit 1
  fi
}

ensure_soundfont_asset() {
  local cached_soundfont="$SOUNDFONT_CACHE_DIR/$SOUNDFONT_NAME"
  mkdir -p "$SOUNDFONT_CACHE_DIR"

  if [[ ! -f "$cached_soundfont" ]] || \
     [[ "$(shasum -a 256 "$cached_soundfont" | awk '{print $1}')" != "$SOUNDFONT_SHA256" ]]; then
    curl -L --fail --output "$cached_soundfont.download" "$SOUNDFONT_URL"
    if [[ "$(shasum -a 256 "$cached_soundfont.download" | awk '{print $1}')" != "$SOUNDFONT_SHA256" ]]; then
      rm -f "$cached_soundfont.download"
      echo "SoundFont SHA-256 mismatch" >&2
      exit 1
    fi
    mv "$cached_soundfont.download" "$cached_soundfont"
  fi

  if [[ ! -s "$cached_soundfont" ]]; then
    echo "SoundFont download failed: $cached_soundfont" >&2
    exit 1
  fi

  echo "$cached_soundfont"
}

install_soundfont_into_artifact() {
  local destination="$1"
  local soundfont_path="$2"
  local game_dir="$destination/Contents/Game"
  local config_path="$game_dir/mkxp.json"

  mkdir -p "$game_dir"
  cp -f "$soundfont_path" "$game_dir/$SOUNDFONT_NAME"

  ruby -rjson -e '
    path = ARGV.fetch(0)
    payload = JSON.parse(File.read(path))
    payload["midiSoundFont"] = "soundfont.sf2"
    File.write(path, JSON.pretty_generate(payload))
  ' "$config_path"
}

sign_helper_app() {
  local app_path="$1"
  local sign_args=(--force --sign "$SIGNING_IDENTITY")
  local code_path

  if [[ ! -d "$app_path" ]]; then
    echo "Helper app not found for signing: $app_path" >&2
    exit 1
  fi

  xattr -dr com.apple.quarantine "$app_path" 2>/dev/null || true
  if [[ "$SIGNING_MODE" == "release" ]]; then
    sign_args+=(--timestamp --options runtime)
  fi

  while IFS= read -r code_path; do
    [[ -n "$code_path" ]] || continue
    codesign "${sign_args[@]}" "$code_path"
  done < <(list_macho_files "$app_path/Contents" | \
    awk '{ print length, $0 }' | sort -rn | cut -d' ' -f2-)

  codesign "${sign_args[@]}" "$app_path"
  codesign --verify --deep --strict --verbose=2 "$app_path"
}

finalize_artifact_metadata() {
  local variant="$1"
  local metadata="$ARTIFACT_ROOT/$variant/metadata.json"
  local executable="$ARTIFACT_ROOT/$variant/mkxp-z.app/Contents/MacOS/mkxp-z-arm64"
  local executable_sha256
  executable_sha256="$(shasum -a 256 "$executable" | awk '{print $1}')"
  ruby -rjson -e '
    path, sha = ARGV
    payload = JSON.parse(File.read(path))
    payload["executableSHA256"] = sha
    File.write(path, JSON.pretty_generate(payload) + "\n")
  ' "$metadata" "$executable_sha256"
}

source_stamp="$(resolve_source_stamp)"
source_snapshot=""
if [[ "$REUSE_BUILD_PRODUCTS" -eq 0 ]]; then
  source_snapshot="$(prepare_source_snapshot "$source_stamp")"
fi
cached_soundfont="$(ensure_soundfont_asset)"

for variant in "${VARIANTS[@]}"; do
  branch="$(resolve_branch "$variant")"
  requested_runtime="$(resolve_requested_runtime "$variant")"
  echo "==> Building mkxp-z helper for $variant ($requested_runtime via $branch)"

  if [[ "$REUSE_BUILD_PRODUCTS" -eq 1 ]]; then
    workspace="$SAFE_BUILD_ROOT/$variant/workspace"
    if [[ ! -d "$workspace" || ! -f "$SAFE_BUILD_ROOT/$variant/source-stamp" ]] ||
       [[ "$(<"$SAFE_BUILD_ROOT/$variant/source-stamp")" != "$source_stamp" ]]; then
      echo "Cannot reuse $variant build products: source stamp is missing or stale." >&2
      exit 1
    fi
  else
    workspace="$(copy_upstream "$variant" "$source_snapshot" "$source_stamp")"
    patch_ruby_branch "$workspace" "$branch" "$variant"
    seed_shared_core_cache "$workspace"
    strip_openssl_from_dependencies "$workspace"
    build_variant_dependencies "$workspace"
    if [[ "$variant" == "ruby18" ]]; then
      patch_ruby18_extinit_for_zlib "$workspace"
      rebuild_ruby18_with_zlib_registration "$workspace"
      validate_ruby18_zlib_registration "$workspace"
    fi
    if [[ "$variant" == "ruby19" ]]; then
      rebuild_ruby19_with_zlib "$workspace"
      validate_ruby19_zlib "$workspace"
    fi
    ensure_optional_stub_archives "$workspace"
    refresh_shared_core_cache "$workspace"
    normalize_ruby_layout "$workspace"
    build_helper_app "$workspace" "$variant"
  fi
  copy_artifact "$workspace" "$variant" "$branch" "$requested_runtime" "$source_stamp"
  validate_artifact_without_openssl "$ARTIFACT_ROOT/$variant/mkxp-z.app"
  install_soundfont_into_artifact "$ARTIFACT_ROOT/$variant/mkxp-z.app" "$cached_soundfont"
  sign_helper_app "$ARTIFACT_ROOT/$variant/mkxp-z.app"
  finalize_artifact_metadata "$variant"
done

echo
echo "mkxp-z helper artifacts written to $ARTIFACT_ROOT"
audit_args=(--validate-only --strict --signing-mode "$SIGNING_MODE")
for variant in "${VARIANTS[@]}"; do
  audit_args+=(--variant "$variant")
done
"$ROOT_DIR/Scripts/package_mkxp_helpers.sh" "${audit_args[@]}" "$ARTIFACT_ROOT"
