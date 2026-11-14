# Spike evidence (Q0 S-1, S-2, S-3)

One file per spike: `S-1.md`, `S-2.md`, `S-3.md`. Each records the date, the commit of every repo involved, the commands run, the result (pass / fail / fallback chosen) and **decoded** token claims.

Never commit a raw token, client secret or `.env`. Before pasting decoded claims, remove the signature and replace secrets with `<redacted>`. Raw captures go in a `raw/` subfolder, which `.gitignore` excludes.
