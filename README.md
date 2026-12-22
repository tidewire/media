# media

[![ci](https://github.com/tidewire/media/actions/workflows/ci.yml/badge.svg)](https://github.com/tidewire/media/actions/workflows/ci.yml)

Asterisk media server of the [tidewire SIP server](https://github.com/tidewire/sip-server): announcements, voicemail and the echo test (`*43`). Only [kamailio](https://github.com/tidewire/kamailio) talks to it (SIP on `127.0.0.1:5080`), RTP flows directly between the phones and `PUBLIC_IP`:47000-47999.

Image: `ghcr.io/tidewire/media` with tags `latest`, `sha-<commit>` and the Asterisk version (e.g. `24.0.0`).

## Image
Asterisk 24 LTS built from source on Arch Linux (glibc, OpenSSL 4.1 from the Arch repositories, pinned with the build arg `ARCH_SNAPSHOT`, an [Arch Linux Archive](https://archive.archlinux.org) date), with the bundled pjproject. `patches/` holds the OpenSSL 4 fixes from the Asterisk 24 branch (not in 24.0.0; drop them when `ASTERISK_VERSION` includes them) and `04-dtls-groups.patch`, the endpoint option `dtls_groups` (key exchange groups of DTLS-SRTP, not in Asterisk). The open source Opus codec comes from [traud/asterisk-opus](https://github.com/traud/asterisk-opus) (`ASTERISK_OPUS_COMMIT`, the commit Alpine uses) and is built inside the Asterisk tree. `res_stir_shaken` is disabled (unused, does not build with libjwt 3).

The final image is distroless (`FROM scratch`): asterisk, only the modules `config/modules.conf` loads, their shared libraries, the prompts and [`tw`](https://github.com/tidewire/tools); no shell. A module added to `modules.conf` is picked up at build time. It runs as uid/gid **10062**; an existing voicemail volume needs a one-time `chown -R 10062:10062`.

## Configuration
`config/` is copied to `/etc/asterisk-templates/`; the entrypoint (`tw render`) renders it to `/etc/asterisk` on every start and replaces `@PUBLIC_IP@`, `@DB_HOST@`, `@DB_PORT@` and `@DB_PASSWORD@`:

| Variable | Description |
|---|---|
| `PUBLIC_IP` | required, address for RTP |
| `DB_PASSWORD` | required, password of the PostgreSQL user `kamailio` |
| `DB_HOST`, `DB_PORT` | default `127.0.0.1`, `5432` |

Voicemail boxes are read from the [postgres](https://github.com/tidewire/postgres) views `vm_mailbox`, `ps_endpoints` and `ps_aors`; messages are stored in `/var/spool/asterisk/voicemail` (mount a volume).

Codecs: Opus, G.722, A-law, µ-law and G.729 (pass-through only), plain RTP or SRTP (SDES and DTLS). SDES suites: AES-128-CM, AES-256-CM, AES-128-GCM and AES-256-GCM (the AES-256 and GCM suites are off by default in Asterisk and enabled in the `Dockerfile`); the first supported one of the offer is used. An optional offer (`a=crypto` on `RTP/AVP`) without a supported suite is answered with plain RTP. For DTLS there are three endpoints that differ in the post-quantum key exchange (setting `dtls_pqc`): `kamailio-dtls` (hybrid preferred), `kamailio-dtls-pqc` (hybrid only) and `kamailio-dtls-classic`. The same three exist as `kamailio-dtls-avp...` for phones that offer DTLS-SRTP as optional (`a=fingerprint` on `RTP/AVP`, e.g. Unify CP700). The official English prompts are included per codec, so only Opus calls are transcoded.

Echo test: kamailio sends `*43` to the extension `echo`, which plays `demo-echotest`, echoes the caller's audio until `#` or hangup, then plays `demo-echodone`. It uses the same codecs and SRTP as the other services.

The whole container runs as user `asterisk` (10062), so rendering needs no root and there is no `su-exec`.

## Health
`HEALTHCHECK` runs `tw sip-ping`: SIP OPTIONS over UDP to `SIP_HEALTHCHECK` (default `127.0.0.1:5080`), healthy on a 200 reply.

Details on voicemail, MWI and announcements: [sip-server README](https://github.com/tidewire/sip-server#voicemail-and-announcements).

## Build
`docker build -t ghcr.io/tidewire/media .`

Prompt versions and formats can be changed with the build args `CORE_SOUNDS`, `EXTRA_SOUNDS` and `SOUND_FORMATS`.
