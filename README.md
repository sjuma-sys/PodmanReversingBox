# malbox — ephemeral REMnux malware RE container

Replaces a disposable analysis VM on a host without virtualisation. Every run
starts from the pristine image; nothing survives except what you write to `-w`.

## Layout

    malbox               launcher (put this on your PATH)
    pm                   podman wrapper pinned to this project's overlay store
    verify-malbox.sh     re-proves the isolation + ephemerality properties
    export-malbox.sh     builds dist/ (portable archive + installer)
    build/               Dockerfile, helper scripts, note generator
    build/make-notes.py  regenerates the org-roam notes in ~/RoamDir
    dist/                portable archive, checksum, install-malbox.sh
    logs/                build transcripts

## Use

    malbox -s ~/samples -w ~/cases/today          # interactive
    malbox -s ~/samples -- mal-triage /samples/x  # one-shot
    malbox -g -s ~/samples ghidraRun              # GUI

Inside: `malbox-help` (cheat sheet), `malbox-audit` (verify 181 tools),
`install-report` (what installed at build time).

## Rebuilding

    cd build && ../pm build --network=host -t localhost/malbox:latest -f Dockerfile .

Use `./pm`, not bare `podman` — the default store on this host uses the `vfs`
driver, which would copy every layer in full and fill the disk.

## Safety

Wine is deliberately absent, so Windows PE samples cannot execute here. That is
what makes a shared-kernel container acceptable for PE analysis. Do **not**
natively execute untrusted Linux ELF samples and expect containment — use
emulation (`speakeasy`, `qiling`) instead.

Full documentation: `~/RoamDir`, notes tagged `:malbox:`, start at "Malbox".
