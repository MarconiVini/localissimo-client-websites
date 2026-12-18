# Localissimo Client Websites — Guia de Implementação

> Plataforma multi-tenant de sites institucionais para clientes do Localissimo.
> Este documento é a fonte de verdade do projeto e **substitui a spec original onde divergir**.
> Origem: análise deep-dive (2026-12-17) da spec original, verificada contra o código do Localissimo (`/home/marcos/mv/projects/localissimo`).
> Princípio da análise: cada decisão termina em **manter / cortar / adiar / adicionar**, com gatilhos objetivos para reabri-las.

---

## 1. Visão

Uma única aplicação Rails hospeda e gerencia os sites institucionais de múltiplos clientes. Cada cliente tem:

- domínio próprio (com TLS),
- identidade visual por **tema de variáveis** (não código sob medida — ver §2-D),
- informações institucionais (sincronizáveis com o Localissimo),
- módulos contratados, ativados centralmente pelo Superadmin (Blog no MVP).

Duas superfícies de administração em um único app:

- **Painel da plataforma** (`/platform`, Superadmin): clientes, domínios, módulos, usuários.
- **Painel do cliente** (`/admin`, Admin/Editor do cliente): conteúdos e configurações do próprio site.

O site público é servido por host: cada domínio de cliente resolve para o tenant correspondente.

## 2. Decisões técnicas (fechadas)

| Tema | Decisão | Justificativa / Referência no Localissimo |
|---|---|---|
| Framework | Rails 8.1.x, Ruby recente, Hotwire, Tailwind CSS | Mesma geração do irmão (`Gemfile` do Localissimo) |
| Pins de gems | `puma ~> 7.2.1` e `json ~> 2.21` | puma 8 starva SQLite em system tests; json 3 quebra decodificação de session cookie no AS 8.1 (`Gemfile:10-16`) |
| Banco | **SQLite no MVP** | Perfil de carga idêntico ao irmão provado (leitura pequena, escrita administrativa esparsa). Backup: Litestream → B2 (padrão `deploy.yml:54-69`). Gatilhos para Postgres em §13 |
| Deploy | Kamal + kamal-proxy, TLS Let's Encrypt na origem | O proxy já emite certificado por host roteado (`deploy.yml:10-15`) — é o mecanismo de TLS dos domínios dos clientes |
| Infra | **Droplet própria** (DigitalOcean, 2 GiB recomendado), zero compartilhamento com o Localissimo | O irmão já ocupa o 1 GiB com `WEB_CONCURRENCY: 1`; sinergia de playbook, nunca de máquina |
| Background/cache | Solid Queue (in Puma) + Solid Cache; Solid Cable presente mas nenhum módulo depende de realtime | Padrão `SOLID_QUEUE_IN_PUMA: true` (`deploy.yml:35-37`) |
| Storage | ActiveStorage + **Cloudflare R2**, bucket **separado**, credenciais própárias, URLs presigned | Config provada no irmão, incluindo `request_checksum_calculation: "when_required"` e cache-control immutable (`storage.yml`) |
| Imagens | image_processing + ruby-vips, variantes processadas no upload | Padrão do irmão |
| Auth | Devise, um modelo `User` com `role` (superadmin/admin/editor) e `tenant_id` nulo para superadmin | Recuperação de senha **com SMTP funcionando** (ver §11-C7) |
| Módulos | Registry central (value object) + estado em **tabela própria** `tenant_modules` | Copiar o desenho de `feature_registry.rb` (semântica "desligado oculta e bloqueia, nada é apagado"). **Sem Flipper** no MVP: ativação de módulo é dado de negócio, não flag operacional (§13 gatilho para Flipper) |
| Editor rico | CKEditor 5 | Já validado em produção no irmão (`Gemfile`) — não reabrir a escolha |
| E-mail | Provider transacional externo (SES / Resend / Postmark — decidir na Fase 0), envio pelo domínio **da plataforma** | Contraexemplo a evitar: o irmão tem Devise `:recoverable` com SMTP de produção comentado (`production.rb:72`) — recuperação de senha morta lá |

## 3. Multi-tenancy — o mecanismo, não a promessa

Isolamento é o requisito que mata a plataforma se falhar. Mecanismo obrigatório:

1. **Resolução de tenant por host**: middleware/`before_action` consulta `domains` (hostname exato) e cai para `{slug}.<domínio-da-plataforma>` como preview. O tenant corrente vive em `Current.tenant` (CurrentAttributes).
2. **Concern de base** `TenantScoped`:
   - controllers públicos e `/admin` exigem `Current.tenant` e escopam toda consulta por ele;
   - models com `tenant_id` validam sua presença;
   - **proibido `default_scope`** — escopo explícito em cada query.
3. **Superadmin** acessa tenants via escopo explícito nos controllers `/platform` (bypass nomeado, nunca implícito).
4. **Testes de isolamento** obrigatórios desde a Fase 1: integração que prova que um admin do tenant A recebe **404** ao pedir URL do tenant B (registro, conteúdo, domínio, upload). Este suite não pode ficar vermelho nunca.

### Resolução de host em desenvolvimento local (sem DNS próprio)

O mecanismo é idêntico ao de produção — só muda o domínio base, via `PLATFORM_HOST` (env/credentials):

- **development**: `lvh.me:3000` — `*.lvh.me` é um wildcard DNS público que resolve para 127.0.0.1 (fallback: `*.sslip.io`, que embute o IP no hostname). O preview de cada tenant funciona imediatamente em `{slug}.lvh.me:3000` (ex.: `acme.lvh.me:3000`), sem configurar nada por tenant; os seeds já criam os tenants acessíveis nesse esquema. *(Verificado funcionando no ambiente local em 2026-12-17; `nip.io` não resolve neste DNS.)*
- **Offline**: `*.localhost` resolve para loopback nos browsers (Chrome/Firefox/Safari) sem rede — aqui resolve para `::1`, e o dev server escuta em `127.0.0.1`: no browser funciona (fallback automático), no terminal use `curl -4 acme.localhost:3000`. Fallback universal: linhas em `/etc/hosts` por tenant em teste, ou dnsmasq local (`address=/.test/127.0.0.1`) para wildcard offline completo.
- **Painéis**: `/admin` e `/platform` respondem no host da plataforma (`app.lvh.me:3000` em dev; domínio real em produção).
- **Testes**: request specs com `host! "acme.lvh.me"`; system specs com o host do Capybara no mesmo esquema — o suite de isolamento (item 4) roda sobre isso, exercitando exatamente a resolução de produção.

## 4. Modelo de dados

### Fase 1 — núcleo

```
tenants
  name, slug (unique), status (active/suspended)
  # tema
  logo (ActiveStorage), favicon (ActiveStorage), og_default_image (ActiveStorage)
  primary_color, secondary_color, font_family (defaults na constante Theme::PRESETS)
  # institucional
  description (text), address_*, whatsapp, social_links (jsonb: instagram/facebook/…)
  # integrações
  ga4_measurement_id (string, nullable)
  search_console_verification (string, nullable — meta tag ou TXT)
  contact_form_email (string — destino dos envios do formulário)
timestamps

users
  tenant_id (nullable; nulo = superadmin), email (unique), password_digest
  role (integer enum: superadmin/admin/editor), blocked (bool, default false)

domains
  tenant_id, hostname (unique, lowercase)
  verification_token, status (dns_pending/verified/tls_ok/failed)
  primary (bool — um por tenant), last_checked_at

pages
  tenant_id, slug, title, template (home/about/services/contact/custom)
  content (rich text — corpos editáveis), position, system (bool — página padrão não removível)
  seo_title, seo_description, og_image (ActiveStorage, nullable)
  # templates fixos renderizam seções específicas; "custom" renderiza o corpo rico

contact_messages
  tenant_id, name, email, phone, message, status (new/read/archived)
  ip_hash (string — LGPD: hash, nunca IP cru), created_at

visit_events            # analytics first-party (padrão visit_event.rb do irmão)
  tenant_id, kind (pageview/whatsapp_click/form_submit)
  path, referrer_host, device (mobile/desktop/tablet), ip_hash, created_at
  # agregação em runtime com Solid Cache; sem dashboard externo no MVP

localissimo_syncs (Fase 1.5) — ou colunas em tenants:
  localissimo_business_id (int, nullable), synced_at (datetime, nullable)
  # snapshot denormalizado: name/description/address/contacts/opening_hours
  # armazenado em tenants.sync_payload (jsonb) para render estável offline
```

### Fase 2 — módulos

```
tenant_modules
  tenant_id, module_key (string — chave do registry), enabled (bool)
  unique(tenant_id, module_key)
  # registrada para TODO tenant conhecido (inclusive future:false) ao criar o tenant

blog_categories
  tenant_id, name, slug  — unique(tenant_id, slug)

blog_posts
  tenant_id, blog_category_id (nullable), author_id (users)
  title, slug (unique por tenant), excerpt, content (rich), cover (ActiveStorage)
  status (draft/published), published_at (datetime, nullable)
  # published_at é gravado ao publicar; o AGENDADOR é fase 3 — a coluna torna o corte reversível
  seo_title, seo_description, og_image_override
```

Sem tags, sem artigos relacionados (§12). Módulos futuros (Galeria, Depoimentos, FAQ, Portfólio, Equipe, Eventos, Newsletter…) entram **só como entradas `future: true` no registry** — sem tabelas, sem código.

## 5. Sistema de módulos (registry)

Value object no estilo `feature_registry.rb` do irmão:

```ruby
ModuleRegistry.register(
  key: "blog", label: "Blog", description: "…",
  admin_path: "/admin/blog/posts",
  menu_label: "Blog",           # exibição no menu público (configurável por tenant)
  show_in_menu_default: true,
  future: false
)
ModuleRegistry.register(key: "gallery", label: "Galeria de Fotos", future: true)
```

Contrato por módulo: rotas públicas montadas sob namespace próprio (`/blog/...`) **com constraint que exige ativação**; seção no `/admin` renderizada só se ativado; entrada no sitemap e no menu quando `show_in_menu`; **desativar oculta e bloqueia, nunca apaga dados** (semântica já provada no irmão).

Painel do Superadmin: lista do registry com toggle por cliente. Ativar módulo sem implementação (future) → bloqueado na UI.

## 6. Site público e tema

**Tema por variáveis é o mecanismo padrão** — resolve a contradição "código sob medida" × "dezenas/centenas de sites":

- biblioteca compartilhada de componentes (hero, seções de conteúdo, cards, navbar, footer, botão WhatsApp);
- tema = logo + 2 cores + fonte, injetados como CSS variables no `<head>`;
- presets de tema prontos (3–4) para onboarding rápido;
- código sob medida por cliente é **exceção comercial** (cobrada à parte), nunca o caminho default.

Páginas padrão (templates fixos, conteúdo editável):

- **Home**: hero (logo, slogan, CTA WhatsApp), destaques, CTA contato;
- **Sobre**: texto rico + institucional sincronizado (endereço, horários);
- **Serviços/Produtos**: texto rico + lista simples editável;
- **Contato**: formulário + dados de contato + mapa opcional;
- **Footer**: endereço, horários de funcionamento, redes, links de política.

Todos os templates responsivos, com `turbo` e imagens via variants R2.

## 7. SEO (núcleo, não enfeite)

- meta title/description por página e por post, com defaults derivados do tenant;
- Open Graph: defaults do tenant (og_default_image) + override por página/post;
- canonical em todas as páginas;
- **`sitemap.xml` por tenant** (páginas + posts publicados) e **`robots.txt` por tenant** (allow público, disallow `/admin`, `/platform`, referência ao sitemap) — padrão do irmão (sitemap dinâmico em `routes.rb`);
- favicon por tenant; URLs amigáveis em tudo.

## 8. Analytics

### GA4 — só injeção (dashboard via API é Fase 3)

- se `tenants.ga4_measurement_id` presente, injeta gtag **com Consent Mode default denied**;
- padrão ETag-friendly do irmão (`_google_analytics.html.erb`): `send_page_view: false` + disparo em `turbo:load`;
- eventos custom via dataLayer: `whatsapp_click`, `form_submit` (contrato fixo — quando os dashboards vierem, já existem);
- **zero credenciais Google no MVP**. Quando dashboards forem construídos (Fase 3): **uma** credencial da plataforma + OAuth do cliente por propriedade — nunca "credenciais independentes por cliente".

### Painel do cliente — analytics first-party

Sobre `visit_events`, com filtros 7/30/90 dias + período custom:

- visitantes (distinct ip_hash/dia), pageviews, evolução diária;
- origem (referrer_host), páginas mais acessadas, dispositivos;
- cliques no WhatsApp, envios de formulário;
- agregações em Solid Cache.

Mais LGPD-friendly que espelhar GA4 e cobre a lista de indicadores da spec original.

### Search Console — só verificação

Campo `search_console_verification` renderizado no `<head>` + instruções no painel. O cliente usa o Search Console direto. Dashboard de SC via API = Fase 3 (e nasceria vazio — domínio novo não tem dados).

## 9. Integração com o Localissimo (Fase 1.5)

Sistemas independentes: bancos, droplets, credenciais e código separados; integração **apenas por HTTPS**. Sem SSO (contradiz a independência). Sem compartilhamento de conteúdo — só cadastro institucional.

**Direção: pull unidirecional (sites puxam). Com isso, "tratamento de conflitos" deixa de existir** — a última sincronização vence, dados sincronizados são **read-only no painel do cliente** (quem edita o cadastro é o Localissimo; override local é evolução futura).

### Lado Localissimo (trabalho no repo irmão — pequeno)

- `GET /api/v1/businesses/:id` — controller read-only, autenticação **Bearer token por site cliente** (molde do scope `/impressora`: token por device, 404 indistinto em falha);
- payload 1:1 com o que já existe: `Business` (name, description, slug, endereço denormalizado, city/state/postal_code, lat/lng), `Contact` (tipos whatsapp/instagram/phone/email…), `OpeningHour` estruturado, logo como URL do R2;
- **expondo apenas businesses published+approved** (`Business.publicly_visible` já existe);
- tabela simples de tokens de API (token, label do site, ativo).

### Lado sites

- job noturno (Solid Queue) de pull + botão "sincronizar agora" no `/admin`;
- grava snapshot denormalizado (`sync_payload` jsonb) + `synced_at` visível no painel;
- **o site sempre renderiza o snapshot local** — se o Localissimo cair, o site público não é afetado (coerente com a independência da §9 da spec original);
- push/webhook (Localissimo → sites, HMAC no molde `webhooks/melhor-envio`) = Fase 3.

## 10. Domínios personalizados

- model `Domain` com ciclo: `dns_pending → verified → tls_ok` (ou `failed`), verificação por registro (A → IP da plataforma, ou TXT/CNAME com token);
- **TLS pelo kamal-proxy** (emite Let's Encrypt por host roteado — comportamento atual do `localissimo.com.br`);
- **fluxo manual no MVP**: Superadmin adiciona hostname → painel mostra instrução DNS + status → após verificar, rota adicionada no proxy (runbook documentado, status visível no painel);
- redirecionamento www/apex e `primary` domain por tenant;
- **automação self-service (API do proxy + ACME DNS-01) adiada** para a fase de centenas de clientes (§13).

## 11. Segurança, LGPD e operação

- **Rate limiting** com o mecanismo nativo do Rails 8 (sem Rack::Attack): POST de login, recuperação de senha e formulário de contato;
- **honeypot** + validação no formulário público;
- uploads: whitelist de content type, limite de tamanho, variantes vips;
- credenciais/tokens via `rails credentials` + Kamal secrets; nada em código;
- **CSP com nonce habilitada por decisão consciente** (o irmão deixa comentada; aqui injetamos gtag em centenas de domínios — CSP bem feita protege mais do que atrapalha);
- **SMTP transacional funcionando desde o primeiro deploy** (ver §2) — recuperação de senha é fluxo crítico;
- **LGPD mínimo**: banner de cookies com Consent Mode (default denied), página de política de privacidade por tenant (template), `ip_hash` em vez de IP cru nos eventos. Aparato completo (DPO-grade) adiada;
- **404/500 por tenant** com a marca do cliente (os estáticos do proxy continuam para 503/504 globais);
- **backups**: Litestream → B2 + **drill mensal de restore documentado** (restore em volume de scratch + boot do app). RPO/RTO escritos. Backup não testado não é backup;
- **monitoramento**: Sentry ou GlitchTip (decidir na Fase 0) + uptime no `/up` (padrão do healthcheck do Kamal).

## 12. Escopo — cortes e adições consolidados

### Cortado/adiado da spec original

| Item | Veredito | Substituto no MVP |
|---|---|---|
| Dashboard GA4 via Analytics Data API | **Cortar** (item mais caro, menor valor próprio) | Injeção do gtag + first-party (§8) |
| Search Console via API | **Cortar** | Campo de verificação (§8) |
| Credenciais Google por cliente | **Cortar** | Zero credenciais; 1 credencial da plataforma na Fase 3 |
| Módulo Galeria no MVP | **Cortar** — não ensina nada novo, dobra superfície de CRUD | Entrada `future: true` no registry |
| Agendamento de publicações | **Adiar** | Coluna `published_at` agora (corte reversível) |
| Tags | **Cortar** | Categorias bastam; evita páginas finas de tag |
| Artigos relacionados | **Adiar** | "Últimos da categoria" quando houver insumo |
| SSO Localissimo ↔ sites | **Cortar definitivo** | Contas Devise separadas |
| Tratamento de conflitos de sincronização | **Cortar** | Pull unidirecional + snapshot (§9) |
| PostgreSQL | **Adiado** — SQLite no MVP | Gatilhos objetivos em §13 |
| Flipper | **Adiado** | Tabela `tenant_modules` (§13 gatilho) |
| Impersonação (pretender) | **Adiada** (Fase 3, suporte) | Superadmin inspeciona dados direto no dia 1 |
| Automação self-service de domínios/TLS | **Adiada** | Runbook manual (§10) |
| Webhook de push Localissimo→sites | **Adiado** | Pull noturno + manual (§9) |

### Adicionado (faltava na spec)

| Item | Por quê |
|---|---|
| Mecanismo de isolamento testado (§3) | "Isolamento rigoroso" sem mecanismo é promessa |
| Pipeline de domínios: verificação DNS + TLS kamal-proxy + runbook (§10) | A spec promete domínio+HTTPS sem dizer como |
| sitemap.xml + robots.txt por tenant (§7) | O produto do site é ser encontrado |
| Favicon + OG defaults por tenant (§7) | Compartilhamento em redes é o caso de uso nº 1 |
| Formulário de contato completo (model, destino, spam, rate limit) | A spec conta "envios de formulários" no analytics sem ter o formulário |
| SMTP transacional decidido e funcionando | Recuperação de senha morta = ticket manual |
| LGPD mínimo (banner + Consent Mode + política) (§11) | GA4 sem consentimento transfere IP ao Google com o cliente como controlador |
| Tema por variáveis (§6) | "Código sob medida" não escala para dezenas/centenas |
| Drill de restore + RPO/RTO (§11) | Replicação ≠ recuperável |
| Rate limit nos pontos públicos (§11) | "Proteção contra requisições maliciosas" sem mecanismo |
| Monitoramento nomeado (§11) | Ferramenta decidida, não intenção |
| Analytics first-party no painel (§8) | Substituto do dashboard GA4, mais LGPD-friendly |

## 13. Gatilhos de revisão (escritos, não de memória)

| Gatilho | Decisão a reabrir |
|---|---|
| 2º servidor de app precisando do mesmo banco | Migrar SQLite → PostgreSQL |
| "database is locked" em produção / jobs pesados competindo com a UI | Migrar SQLite → PostgreSQL |
| Necessidade de RLS, FTS com ranking ou managed DB/HA | Migrar SQLite → PostgreSQL |
| Rollouts percentuais / experimentos por feature | Trocar `tenant_modules` por Flipper |
| > ~50 clientes ou demanda de self-service de domínio | Automatizar verificação DNS + TLS (API do proxy + DNS-01) |
| Dashboards Google entrarem na pauta | 1 credencial da plataforma + OAuth por tenant |

## 14. Decisão de negócio pendente (pré-implementação)

**Quem é dono do "blog do cliente"?** O Localissimo já reservou `Post#post_type = :client_article` para um futuro blog do negócio **no diretório** (`post.rb:64-69`, tipo existente mas sem criador/renderizador). Se os dois produtos nascerem sem coordenação, haverá duas casas concorrentes para o mesmo recurso. **Recomendação: a plataforma nova é a dona do blog do cliente**; o tipo reservado no diretório é desativado/removido ou reinterpretado. Decidir antes da Fase 2 (Blog).

Outras pendências da Fase 0: nome/domínio da plataforma, provider de e-mail, ferramenta de monitoramento, tamanho da droplet (2 GiB recomendado por headroom de processamento de imagem).

## 15. Fases de execução

### Fase 0 — Bootstrap
- [ ] `rails new` (SQLite, Tailwind, Hotwire) **neste diretório** — o `SPEC.md` não colide com o template (usar `rails new .`);
- [ ] pins: `puma ~> 7.2.1`, `json ~> 2.21`; gems: devise, image_processing, aws-sdk-s3, ckeditor5;
- [ ] Dockerfile + `deploy.yml` (Kamal, droplet própria, `SOLID_QUEUE_IN_PUMA`, healthcheck `/up`, error pages) + Litestream como accessory → B2;
- [ ] R2: bucket novo + `storage.yml` presigned com `request_checksum_calculation: "when_required"` (copiar a forma do irmão);
- [ ] credentials/secrets (R2, SMTP, host da plataforma);
- [ ] provider de e-mail + domínio de envio (SPF/DKIM); monitoramento + `/up`;
- **Milestone: o app vazio está no ar com TLS no domínio da plataforma e deploy via `kamal deploy`.**

### Fase 1 — Núcleo lançável
- [ ] Multi-tenant completo (§3) + suite de isolamento;
- [ ] Devise + 3 papéis; `/platform` (Superadmin: clientes, domínios, usuários, toggle de módulos do registry) e `/admin` (painel do cliente);
- [ ] Site público com tema por variáveis + componentes + páginas padrão (§6);
- [ ] Formulário de contato completo + spam + rate limit;
- [ ] SMTP real (Devise mailers funcionando);
- [ ] Domínios: verificação manual + TLS kamal-proxy + runbook (§10);
- [ ] SEO completo (§7): sitemap, robots, favicon, OG, canonical, 404/500 por tenant;
- [ ] LGPD mínimo (§11): banner + Consent Mode + política;
- [ ] GA4 por injeção + eventos dataLayer + analytics first-party no painel (§8);
- **Milestone: primeiro cliente real no ar no domínio dele** (dogfooding fecha a fase).

### Fase 1.5 — Integração Localissimo
- [ ] Endpoint read-only + tokens no repo do Localissimo (§9, lado fonte);
- [ ] Pull noturno + "sincronizar agora"; snapshot + `synced_at`; campos read-only no painel;
- **Milestone: primeiro site servindo cadastro sincronizado do Localissimo.**

### Fase 2 — Módulos
- [ ] Registry + `tenant_modules` + UI de ativação do Superadmin (§5);
- [ ] Módulo Blog completo **sem** agendamento/tags/relacionados (§12): categorias, CRUD, capa, editor, SEO individual, listagem/paginação, mount público `/blog` com constraint, integração com menu/sitemap/analytics;
- **Milestone: blog publicando no ar num cliente real.**

### Fase 3 — Sob demanda real (nenhum item sem cliente pedindo)
Dashboards (first-party rico e/ou GA Data API), Search Console via API, agendamento de posts, Galeria de Fotos, webhook de push, impersonação, automação de domínios, temas adicionais.

## 16. Fora de escopo (v1 — explícito)

Construtor visual (Wix/WordPress), SSO entre plataformas, multi-idioma, e-commerce/agendamento/newsletter, dashboards Google por API, tags, agendamento, relacionados, Galeria, credenciais Google por cliente, envio de e-mail pelo domínio do tenant, automação self-service de DNS/TLS, código sob medida por cliente como mecanismo padrão.

## 17. Padrões de referência no Localissimo

Implementar "na forma de" estes arquivos (padrão, não código):

| Referência | Usar para |
|---|---|
| `app/values/feature_registry.rb` | Desenho do registry de módulos + semântica disable-preserva-dados |
| `config/deploy.yml` | Kamal, droplet pequena, Litestream, error pages, healthcheck |
| `config/storage.yml` | R2 presigned + gotchas (checksum, cache-control) |
| `app/views/shared/_google_analytics.html.erb` | Injeção GA4 ETag-friendly por tenant |
| `app/models/visit_event.rb` | Analytics first-party (janelas, séries, origem) |
| `app/models/contact_message.rb` | Formulário público com triagem |
| `app/models/{business,contact,opening_hour}.rb` | Contrato do payload da integração (§9) |
| scope `/impressora` + `webhooks/melhor-envio` em `config/routes.rb` | Auth de máquina (Bearer) e HMAC |
| `public/robots.txt` + sitemap dinâmico | SEO por agente |
| `Gemfile:10-16` | Pins de puma/json |
