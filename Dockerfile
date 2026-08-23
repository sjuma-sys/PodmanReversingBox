# malbox - REMnux plus the unpacking/deobfuscation tooling the base image lacks.
#
# Deliberate omission: WINE IS NOT INSTALLED. Without a Windows loader, a PE
# sample physically cannot execute in this container even if it is run by
# accident. That is the property that makes a shared-kernel container an
# acceptable PE analysis environment. Do not add wine to this image.
#
# Python CLI tools go through pipx so each lands in its own venv: angr, qiling,
# capa and unblob pin mutually incompatible versions of pyvex/capstone/click and
# would wreck each other -- and REMnux's own Python tools -- in a shared env.

FROM docker.io/remnux/remnux-distro:noble

USER root
ENV DEBIAN_FRONTEND=noninteractive \
    PIPX_HOME=/opt/pipx \
    PIPX_BIN_DIR=/usr/local/bin \
    PATH=/opt/malbox/venv/bin:/usr/local/bin:$PATH

# ---------------------------------------------------------------- 1. apt ----
# Archive/installer formats REMnux does not cover, plus toolchains needed to
# build the handful of tools that have no package.
RUN apt-get update -qq && apt-get install -y --no-install-recommends \
        pipx \
        libarchive-tools genisoimage innoextract unshield \
        arj lhasa ncompress zpaq unar lzip lrzip zstd cpio \
        squashfs-tools dosfstools sleuthkit foremost \
        poppler-utils mupdf-tools swftools \
        python3-tlsh libfuzzy-dev \
        nasm yasm golang-go \
        build-essential cmake pkg-config \
    && rm -rf /var/lib/apt/lists/* \
    && mkdir -p /opt/malbox/yara /opt/malbox/bin

COPY pipx-install.sh /usr/local/sbin/pipx-install
RUN chmod +x /usr/local/sbin/pipx-install

# ------------------------------------------------- 2. binary refinery -------
# The most important single addition: ~200 composable units for carving,
# decoding, decrypting and unpacking. Installed alone because it owns a lot of
# short command names and must not be perturbed by other resolvers.
RUN pipx-install refinery "binary-refinery[all]"

# ---------------------------------------------- 3. unpackers / extractors ---
RUN pipx-install unpack \
        unblob \
        unipacker \
        malduck \
        "pyinstxtractor-ng" \
        unpy2exe \
        decompyle3 \
        xdis

# --------------------------------------------------- 4. analysis CLIs -------
# stringsifter and vipermonkey are handled separately below: the first pins a
# numpy that has no Python 3.12 wheel, the second is not published on PyPI.
RUN pipx-install analysis \
        angr \
        ropper \
        ROPgadget \
        hashid \
        "yaralyzer" \
        "quark-engine"

# ViperMonkey (VBA emulation) exists only on GitHub, not PyPI.
RUN pipx-install vba "git+https://github.com/decalage2/ViperMonkey.git"

# stringsifter pins numpy==1.24.4, which has no cp312 wheel and will not build.
# Installing modern numpy first and then stringsifter with --no-deps works: the
# package's own code is version-agnostic. Its entry points are `rank_strings`
# and `flarestrings`, NOT `stringsifter`.
RUN set -eux; \
    if python3 -m venv /opt/malbox/ss-venv \
       && /opt/malbox/ss-venv/bin/pip install -q --no-cache-dir numpy scikit-learn pandas \
       && /opt/malbox/ss-venv/bin/pip install -q --no-cache-dir --no-deps stringsifter; then \
        ln -sf /opt/malbox/ss-venv/bin/rank_strings  /usr/local/bin/rank_strings; \
        ln -sf /opt/malbox/ss-venv/bin/flarestrings /usr/local/bin/flarestrings; \
        echo "OK       stringsifter (rank_strings, flarestrings)" >> /opt/malbox/install-report.txt; \
    else \
        rm -rf /opt/malbox/ss-venv; \
        echo "FAIL     stringsifter" >> /opt/malbox/install-report.txt; \
    fi

# ------------------------------------------------ 5. research venv ----------
# One shared venv for interactive scripting: the libraries you want available
# from a single `python3` REPL when writing a config extractor by hand.
# Installed one package per pip invocation, deliberately. A single combined
# `pip install a b c ...` is atomic: when one package fails to build (ssdeep
# does, on 3.12) pip installs NOTHING and the whole venv comes out empty.
RUN set -eux; \
    python3 -m venv /opt/malbox/venv; \
    /opt/malbox/venv/bin/pip install --no-cache-dir -q --upgrade pip setuptools wheel; \
    for pkg in pefile lief capstone unicorn keystone-engine \
               yara-python olefile oletools msoffcrypto-tool \
               dnfile dncil pdfminer.six \
               r2pipe rzpipe frida malduck \
               construct pycryptodome \
               py-tlsh androguard \
               vivisect viv-utils \
               requests ipython ssdeep; do \
        if /opt/malbox/venv/bin/pip install --no-cache-dir -q "$pkg"; then \
            echo "OK       venv:$pkg" >> /opt/malbox/install-report.txt; \
        else \
            echo "FAIL     venv:$pkg" >> /opt/malbox/install-report.txt; \
        fi; \
    done

# ------------------------------------------------ 6. JS deobfuscators -------
# REMnux ships box-js but none of the modern static deobfuscators. These three
# cover the bulk of current JS: webcrack for webpack/obfuscator.io bundles,
# restringer for generic string-array unwrapping, and the obfuscator.io-specific
# reverser for what restringer leaves behind.
RUN npm install -g --no-fund --no-audit --loglevel=error \
        webcrack \
        restringer \
        obfuscator-io-deobfuscator \
        js-beautify \
    && npm cache clean --force \
    ; echo "npm stage exit=$?" >> /opt/malbox/install-report.txt

# --------------------------------------------------- 7. standalone bins -----
# gef (gdb enhanced), cpu_rec (architecture ID for blobs), blobrunner-style
# helpers, and JPEXS for the Flash samples that still turn up in old cases.
RUN set -eux; \
    curl -fsSL -o /opt/malbox/gef.py https://gef.blah.cat/py 2>/dev/null \
      && echo "source /opt/malbox/gef.py" > /etc/gdb/gdbinit.d-gef \
      && mkdir -p /etc/gdb && echo "source /opt/malbox/gef.py" >> /etc/gdb/gdbinit \
      && echo "OK       gef" >> /opt/malbox/install-report.txt \
      || echo "FAIL     gef" >> /opt/malbox/install-report.txt; \
    git clone --depth 1 https://github.com/airbus-seclab/cpu_rec /opt/malbox/cpu_rec 2>/dev/null \
      && echo "OK       cpu_rec" >> /opt/malbox/install-report.txt \
      || echo "FAIL     cpu_rec" >> /opt/malbox/install-report.txt

# ------------------------------------------------------ 8. YARA rules -------
# Extra rulesets on top of REMnux's /usr/local/yara-rules, exposed through the
# yara-scan wrapper.
RUN set -eux; \
    cd /opt/malbox/yara; \
    for repo in \
        "https://github.com/Neo23x0/signature-base signature-base" \
        "https://github.com/elastic/protections-artifacts elastic" \
        "https://github.com/malpedia/signator-rules malpedia" ; do \
        set -- $repo; \
        git clone --depth 1 "$1" "$2" 2>/dev/null \
          && echo "OK       yara:$2" >> /opt/malbox/install-report.txt \
          || echo "FAIL     yara:$2" >> /opt/malbox/install-report.txt; \
    done; \
    find /opt/malbox/yara -name '.git' -type d -prune -exec rm -rf {} + 2>/dev/null || true; \
    ln -sf /usr/local/yara-rules /opt/malbox/yara/remnux 2>/dev/null || true


# ------------------------------------------------------ de4dot (mono) ------
# The image ships the .NET *runtime* but no SDK, so nothing can be built from
# source here. de4dot-cex is a prebuilt .NET Framework build, and the base
# already has mono to run it -- which is how REMnux has always shipped de4dot.
# Pinned to a release tag so the image stays reproducible.
RUN set -eux; \
    URL="https://github.com/ViRb3/de4dot-cex/releases/download/v4.0.0/de4dot-cex.zip"; \
    if curl -fsSL -o /tmp/de4dot.zip "$URL"; then \
        mkdir -p /opt/malbox/de4dot && \
        unzip -q -o /tmp/de4dot.zip -d /opt/malbox/de4dot && \
        printf '#!/bin/sh\nexec mono /opt/malbox/de4dot/de4dot.exe "$@"\n' > /usr/local/bin/de4dot && \
        chmod +x /usr/local/bin/de4dot && \
        echo "OK       de4dot (de4dot-cex v4.0.0 under mono)" >> /opt/malbox/install-report.txt; \
    else \
        echo "FAIL     de4dot (download)" >> /opt/malbox/install-report.txt; \
    fi; \
    rm -f /tmp/de4dot.zip

# --------------------------------------- Didier Stevens extra scripts -------
# The base carries most of the suite but not pecheck; grab the few that are
# missing and expose them on PATH.
RUN set -eux; \
    cd /opt/malbox; \
    if git clone --depth 1 https://github.com/DidierStevens/DidierStevensSuite.git ds 2>/dev/null; then \
        for s in pecheck.py format-bytes.py file-magic.py strings.py \
                 decoder-xor1.py translate.py cut-bytes.py; do \
            [ -f "ds/$s" ] || continue; \
            n="${s%.py}"; \
            printf '#!/bin/sh\nexec python3 /opt/malbox/ds/%s "$@"\n' "$s" > "/usr/local/bin/$n"; \
            chmod +x "/usr/local/bin/$n"; \
        done; \
        echo "OK       DidierStevensSuite extras" >> /opt/malbox/install-report.txt; \
    else \
        echo "FAIL     DidierStevensSuite extras" >> /opt/malbox/install-report.txt; \
    fi

# ------------------------------------------- shellcode emulation note ------
# scdbg is deliberately NOT here. It needs libemu, which is unmaintained and
# does not build against a modern toolchain (tried: autoconf/automake/libtool
# present, still fails). speakeasy and qiling are both in the base image, both
# emulate shellcode, and both are actively maintained -- use those instead.

# --------------------------------------------------- PSDecode (PowerShell) --
# PowerShell deobfuscation module. Not in the REMnux base despite pwsh being
# there. Installed AllUsers so it resolves from the read-only rootfs at runtime.
# Installed from source, not PSGallery: the gallery nupkg fails to unpack here
# ("End of Central Directory record could not be found").
RUN set -eux; \
    MP=/usr/local/share/powershell/Modules; \
    mkdir -p "$MP"; \
    if git clone --depth 1 -q https://github.com/R3MRUM/PSDecode "$MP/PSDecode" 2>/dev/null \
       && rm -rf "$MP/PSDecode/.git" "$MP/PSDecode"/*.zip \
       && pwsh -NoProfile -Command "Import-Module PSDecode -ErrorAction Stop" >/dev/null 2>&1; then \
        printf '#!/bin/sh\nexec pwsh -NoProfile -Command "Import-Module PSDecode; PSDecode -Verbose \\"$1\\""\n' \
            > /usr/local/bin/PSDecode; \
        chmod +x /usr/local/bin/PSDecode; \
        echo "OK       PSDecode (from source)" >> /opt/malbox/install-report.txt; \
    else \
        rm -rf "$MP/PSDecode"; \
        echo "FAIL     PSDecode" >> /opt/malbox/install-report.txt; \
    fi

# ------------------------------------------------- smali (Android) ---------
RUN set -eux; \
    for t in smali baksmali; do \
        URL="https://github.com/baksmali/smali/releases/download/3.0.9/${t}-3.0.9-fat-release.jar"; \
        if curl -fsSL -o "/opt/malbox/${t}.jar" "$URL" 2>/dev/null; then \
            printf '#!/bin/sh\nexec java -jar /opt/malbox/%s.jar "$@"\n' "$t" > "/usr/local/bin/${t}"; \
            chmod +x "/usr/local/bin/${t}"; \
            echo "OK       $t" >> /opt/malbox/install-report.txt; \
        else \
            echo "FAIL     $t" >> /opt/malbox/install-report.txt; \
        fi; \
    done

# ------------------------------------------------- JPEXS ffdec (Flash) -----
RUN set -eux; \
    cd /tmp; \
    URL=$(curl -fsSL https://api.github.com/repos/jindrapetrik/jpexs-decompiler/releases/latest \
          | grep -oP '"browser_download_url":\s*"\K[^"]*ffdec_\d[^"]*\.zip' | head -1); \
    if [ -n "$URL" ] && curl -fsSL -o ffdec.zip "$URL"; then \
        mkdir -p /opt/malbox/ffdec && unzip -q -o ffdec.zip -d /opt/malbox/ffdec && \
        printf '#!/bin/sh\nexec java -jar /opt/malbox/ffdec/ffdec.jar "$@"\n' > /usr/local/bin/ffdec && \
        chmod +x /usr/local/bin/ffdec && \
        echo "OK       ffdec (JPEXS)" >> /opt/malbox/install-report.txt; \
    else \
        echo "FAIL     ffdec (JPEXS)" >> /opt/malbox/install-report.txt; \
    fi; \
    rm -f /tmp/ffdec.zip

# ------------------------------------------------ angr (dedicated venv) ----
# angr is a library, not a CLI, so `pipx install angr` fails with "no apps
# associated". It also pins its own capstone/pyvex, so it gets its own venv
# rather than joining the shared research venv.
RUN set -eux; \
    python3 -m venv /opt/malbox/angr-venv && \
    /opt/malbox/angr-venv/bin/pip install --no-cache-dir -q --upgrade pip wheel && \
    if /opt/malbox/angr-venv/bin/pip install --no-cache-dir -q angr; then \
        printf '#!/bin/sh\nexec /opt/malbox/angr-venv/bin/python "$@"\n' > /usr/local/bin/angr-python; \
        chmod +x /usr/local/bin/angr-python; \
        echo "OK       angr (angr-python)" >> /opt/malbox/install-report.txt; \
    else \
        rm -rf /opt/malbox/angr-venv; \
        echo "FAIL     angr" >> /opt/malbox/install-report.txt; \
    fi


# ------------------------------------------------- 10. helper scripts -------
COPY bin/ /usr/local/bin/
COPY audit.sh /usr/local/bin/malbox-audit
RUN chmod +x /usr/local/bin/mal-triage /usr/local/bin/yara-scan \
             /usr/local/bin/malbox-help /usr/local/bin/malbox-audit \
    && printf '#!/bin/sh\ncat /opt/malbox/install-report.txt\n' > /usr/local/bin/install-report \
    && chmod +x /usr/local/bin/install-report \
    && printf '#!/bin/sh\nexec /opt/ghidra/support/analyzeHeadless "$@"\n' > /usr/local/bin/ghidra-headless \
    && chmod +x /usr/local/bin/ghidra-headless

# ------------------------------------------------------ 11. shell env -------
# The base has no zsh and remnux's login shell is bash, so configure bash.
# profile.d covers login shells; bash.bashrc covers the interactive -c case.
RUN set -eux; \
    mkdir -p /etc/profile.d; \
    { \
      echo '# --- malbox ---'; \
      echo 'export PATH=/opt/malbox/venv/bin:/usr/local/bin:$PATH'; \
      echo 'export MALBOX_YARA=/opt/malbox/yara'; \
      echo 'export MALBOX_OUT=/work'; \
      echo 'alias ll="ls -alF"'; \
    } > /etc/profile.d/malbox.sh; \
    chmod 0644 /etc/profile.d/malbox.sh; \
    { \
      echo ''; \
      echo '. /etc/profile.d/malbox.sh'; \
      echo 'case $- in *i*) [ -z "${MALBOX_QUIET:-}" ] && malbox-help | head -6 ;; esac'; \
    } >> /etc/bash.bashrc

# /work and /samples are bind-mount targets; create them so a run without
# mounts still has somewhere sane to write.
RUN mkdir -p /work /samples && chmod 1777 /work \
    && chown -R remnux:remnux /opt/malbox 2>/dev/null || true

WORKDIR /work
USER remnux
ENV MALBOX=1
CMD ["/bin/bash"]
