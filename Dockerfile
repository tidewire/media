ARG ASTERISK_VERSION=24.0.0
ARG TOOLS_IMAGE=ghcr.io/tidewire/tools:0.1.0
FROM ${TOOLS_IMAGE} AS tools

# Media server (asterisk): announcements, voicemail and echo test, only kamailio talks to it.
# build: Arch Linux (glibc, OpenSSL 4.1), pinned to an Arch Linux Archive snapshot
FROM archlinux:base-devel AS build
ARG ASTERISK_VERSION
ARG ARCH_SNAPSHOT=2026/12/20
# open source opus codec (codec_opus_open_source.so, not part of Asterisk), the
# commit Alpine uses (branch asterisk-13.7), built inside the Asterisk tree
ARG ASTERISK_OPUS_COMMIT=a959f072d3f364be983dd27e6e250b038aaef747
RUN echo "Server=https://archive.archlinux.org/repos/${ARCH_SNAPSHOT}/\$repo/os/\$arch" > /etc/pacman.d/mirrorlist && \
    pacman -Syu --noconfirm --needed git pax-utils python \
        meson ninja openssl jansson libxml2 sqlite util-linux-libs libedit opus speexdsp postgresql-libs && \
    pacman -Scc --noconfirm

# libsrtp from source with the OpenSSL backend: Arch's libsrtp uses NSS, a
# second crypto library that also dlopens its backend (missing in the image).
# The SRTP key derivation is libsrtp's own (OpenSSL 4 offers no SRTP KDF).
ARG LIBSRTP_VERSION=v2.8.3
RUN git -C /tmp clone --depth 1 --branch $LIBSRTP_VERSION https://github.com/cisco/libsrtp && \
    meson setup /tmp/libsrtp/build /tmp/libsrtp --prefix=/usr --libdir=/usr/lib --buildtype=release \
        -Dcrypto-library=openssl -Dcrypto-library-kdf=disabled -Ddoc=disabled -Dtests=disabled && \
    ninja -C /tmp/libsrtp/build install && \
    lddtree /usr/lib/libsrtp2.so.1 | grep -q 'libcrypto.so.4'

# patches/: OpenSSL 4 fixes from the Asterisk 24 branch (main, res_rtp_asterisk,
# bundled pjproject), drop them once ASTERISK_VERSION includes them (24.1.0),
# and 04 the endpoint option dtls_groups (config/pjsip.conf), not in Asterisk
COPY patches/ /tmp/patches/
RUN curl -fsSL "https://downloads.asterisk.org/pub/telephony/asterisk/releases/asterisk-$ASTERISK_VERSION.tar.gz" | tar -xz -C /tmp && \
    cd /tmp/asterisk-$ASTERISK_VERSION && \
    for p in /tmp/patches/*.patch; do patch -p1 --forward < "$p" || exit 1; done && \
    curl -fsSL "https://github.com/traud/asterisk-opus/archive/$ASTERISK_OPUS_COMMIT.tar.gz" | tar -xz -C /tmp && \
    cp -v /tmp/asterisk-opus-$ASTERISK_OPUS_COMMIT/codecs/* codecs/ && \
    # libasteriskssl finds libssl with dlsym(RTLD_NEXT): keep it linked
    sed -i -e 's/ASTSSL_LIBS:=$(OPENSSL_LIB)/ASTSSL_LIBS:=-Wl,--no-as-needed $(OPENSSL_LIB) -Wl,--as-needed/g' main/Makefile && \
    ./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var --libdir=/usr/lib \
        --with-pjproject-bundled --with-jansson-bundled=no --with-opus \
        # no XML documentation: otherwise asterisk needs it at runtime (sorcery/stasis)
        --disable-xmldoc && \
    make menuselect.makeopts && \
    # res_stir_shaken: not used, does not build with libjwt 3
    # ENABLE_SRTP_AES_*: SDES suites AES-256 and AES-GCM, off by default. Without
    # them phones that offer only these as optional SRTP silently get plain RTP
    menuselect/menuselect --disable BUILD_NATIVE --disable res_stir_shaken \
        --enable codec_opus_open_source \
        --enable ENABLE_SRTP_AES_256 --enable ENABLE_SRTP_AES_GCM menuselect.makeopts && \
    make -j$(nproc) && \
    make install && \
    asterisk -V

# menuselect skips options with missing dependencies without an error
RUN test -f /usr/lib/asterisk/modules/codec_opus_open_source.so && \
    nm -D /usr/lib/asterisk/modules/res_srtp.so > /tmp/res_srtp.sym && \
    grep -q srtp_crypto_policy_set_aes_gcm_256_16_auth /tmp/res_srtp.sym && \
    grep -q srtp_crypto_policy_set_aes_cm_256_hmac_sha1_80 /tmp/res_srtp.sym

# official prompts (core + extra) instead of a single 8 kHz GSM set, one file per
# codec so that asterisk plays them without transcoding: G.722, A-law, µ-law,
# G.729 (pass-through only, no G.729 codec) and sln16 (16 kHz linear, the
# source for opus calls: encoded only, there are no official opus prompts)
ARG SOUNDS_URL=https://downloads.asterisk.org/pub/telephony/sounds/releases
ARG CORE_SOUNDS=1.6.1
ARG EXTRA_SOUNDS=1.5.2
ARG SOUND_FORMATS="sln16 g722 alaw ulaw g729"
RUN mkdir -p /sounds/en && \
    for fmt in $SOUND_FORMATS; do \
        for f in core-sounds-en-$fmt-$CORE_SOUNDS extra-sounds-en-$fmt-$EXTRA_SOUNDS; do \
            curl -fsSL "$SOUNDS_URL/asterisk-$f.tar.gz" | tar -xz -C /sounds/en || exit 1; \
        done; \
        test -f /sounds/en/vm-password.$fmt || exit 1; \
    done

FROM build AS rootfs
# runtime rootfs: asterisk and only the modules config/modules.conf loads (they
# are dlopen'ed, so they are listed explicitly), plus their shared-library closure
COPY --from=tools /usr/local/bin/ /usr/local/bin/
COPY config/ /etc/asterisk-templates/
RUN mods=$(sed -nE 's/^load *= *([a-z0-9_]+\.so).*/\/usr\/lib\/asterisk\/modules\/\1/p' /etc/asterisk-templates/modules.conf) && \
    for m in $mods; do test -f "$m" || { echo "missing module $m"; exit 1; }; done && \
    mkrootfs.sh --user asterisk:10062 --root /rootfs \
        /usr/sbin/asterisk /usr/local/bin/tw $mods /etc/asterisk-templates && \
    mkdir -p /rootfs/usr/share/asterisk && cp -a /sounds /rootfs/usr/share/asterisk/sounds && \
    install -d -o 10062 -g 10062 -m 0750 /rootfs/etc/asterisk && \
    install -d -o 10062 -g 10062 /rootfs/var/lib/asterisk /rootfs/var/spool/asterisk/voicemail \
        /rootfs/var/log/asterisk /rootfs/var/run/asterisk

FROM scratch
LABEL org.opencontainers.image.source="https://github.com/tidewire/media" \
      org.opencontainers.image.description="Asterisk media server: announcements, voicemail and echo test. Built from source on Arch Linux (glibc, OpenSSL 4.1), distroless" \
      org.opencontainers.image.licenses="MIT"
COPY --from=rootfs /rootfs/ /
ENV PATH=/usr/local/bin:/usr/sbin:/usr/bin
USER 10062:10062

# configuration templates in /etc/asterisk-templates, rendered to /etc/asterisk on
# every start (@PUBLIC_IP@, @DB_HOST@, @DB_PORT@, @DB_PASSWORD@)
ENTRYPOINT ["/usr/local/bin/tw", "render", "/etc/asterisk-templates", "/etc/asterisk", "--"]
# healthy = pjsip answers SIP OPTIONS on 127.0.0.1:5080
ENV SIP_HEALTHCHECK=127.0.0.1:5080
HEALTHCHECK --interval=30s --timeout=5s --start-period=30s --start-interval=2s --retries=3 \
    CMD ["/usr/local/bin/tw", "sip-ping"]
CMD ["asterisk", "-f"]
