# Localissimo Client Websites

Plataforma multi-tenant de sites institucionais para clientes do Localissimo.

**A fonte de verdade do projeto é o [`SPEC.md`](SPEC.md)** — decisões técnicas, escopo por fase (§15), cortes/adições (§12) e gatilhos de revisão (§13).

## Stack

Rails 8.1 · SQLite (Litestream → B2) · Tailwind 4 · Hotwire · Devise · Active Storage + Cloudflare R2 · Solid Queue/Cache · Kamal + kamal-proxy

## Desenvolvimento local

```bash
bin/setup          # instala gems, prepara bancos
bin/dev            # sobe o app em http://127.0.0.1:3000
```

Preview multi-tenant (SPEC §3 — mecanismo idêntico à produção, só muda o domínio base):

```
{slug}.lvh.me:3000   → site público de cada tenant (wildcard DNS público → 127.0.0.1)
app.lvh.me:3000      → painéis (/admin, /platform)
```

Offline, `*.localhost` resolve nos browsers (no terminal: `curl -4`).

## Testes

```bash
bin/rails test
```

## Deploy

Kamal (config/deploy.yml) — droplet DigitalOcean própria, TLS pelo kamal-proxy,
Solid Queue dentro do Puma, Litestream replicando o SQLite para B2 como accessory.
Os TODOs marcados em `deploy.yml`/`litestream.yml` são os passos manuais da Fase 0
(droplet, DNS, bucket R2, bucket B2, SMTP) — ver SPEC §15.
