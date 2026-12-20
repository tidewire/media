# media

[![ci](https://github.com/tidewire/media/actions/workflows/ci.yml/badge.svg)](https://github.com/tidewire/media/actions/workflows/ci.yml)

Asterisk media server of the [tidewire SIP server](https://github.com/tidewire/sip-server): announcements, voicemail and the echo test (`*43`). Only [kamailio](https://github.com/tidewire/kamailio) talks to it (SIP on `127.0.0.1:5080`), RTP flows directly between the phones and `PUBLIC_IP`:47000-47999.

Image: `ghcr.io/tidewire/media` with tags `latest` and `sha-<commit>`.

## Configuration
`config/` is copied to `/etc/asterisk-templates/`; `entrypoint.sh` renders it to `/etc/asterisk` on every start and replaces `@PUBLIC_IP@`, `@DB_HOST@`, `@DB_PORT@` and `@DB_PASSWORD@`:

| Variable | Description |
|---|---|
| `PUBLIC_IP` | required, address for RTP |
| `DB_PASSWORD` | required, password of the PostgreSQL user `kamailio` |
| `DB_HOST`, `DB_PORT` | default `127.0.0.1`, `5432` |

Voicemail boxes are read from the [postgres](https://github.com/tidewire/postgres) views `vm_mailbox`, `ps_endpoints` and `ps_aors`; messages are stored in `/var/spool/asterisk/voicemail` (mount a volume).

Codecs: Opus, G.722, A-law, µ-law and G.729 (pass-through only), plain RTP or SRTP (SDES and DTLS). The official English prompts are included per codec, so only Opus calls are transcoded.

Echo test: kamailio sends `*43` to the extension `echo`, which plays `demo-echotest`, echoes the caller's audio until `#` or hangup, then plays `demo-echodone`. It uses the same codecs and SRTP as the other services.

Asterisk runs as user `asterisk`: `entrypoint.sh` renders the configuration as root, then starts it with `su-exec`.

## Health
`HEALTHCHECK` runs `/usr/local/bin/healthcheck`: SIP OPTIONS over UDP to `SIP_HEALTHCHECK` (default `127.0.0.1:5080`), healthy on a 200 reply.

## Known log messages
`ERROR … system_create_resolver_and_set_nameservers: There are no local system nameservers configured, resorting to system resolution` appears twice at startup. musl (Alpine) does not give Asterisk the nameserver list of `/etc/resolv.conf`, so res_pjsip uses the system resolver instead. Harmless: media only talks to kamailio on 127.0.0.1.

Details on voicemail, MWI and announcements: [sip-server README](https://github.com/tidewire/sip-server#voicemail-and-announcements).

## Build
`docker build -t ghcr.io/tidewire/media .`

Prompt versions and formats can be changed with the build args `CORE_SOUNDS`, `EXTRA_SOUNDS` and `SOUND_FORMATS`.
