# frozen_string_literal: true

module Public
  # Base do site público: resolução de tenant por host (SPEC §3).
  #
  #   host == PLATFORM_HOST (ou localhost em dev/test) → índice dos sites
  #   {slug}.<PLATFORM_HOST>                           → site do tenant
  #   {slug}.localhost (apenas dev/test, offline)      → site do tenant
  #   host desconhecido                                → 404
  #
  # A Fase 1 adiciona a tabela `domains` (hostnames próprios por cliente +
  # verificação DNS) como primeira fonte de resolução, com o fallback
  # {slug}.<PLATFORM_HOST> mantido para preview.
  class BaseController < ApplicationController
    layout :tenant_layout

    before_action :resolve_tenant!

    private

    def resolve_tenant!
      # Hosts chegam em qualquer caixa (o host authorization do Rails aceita
      # case-insensitive); normalizar antes de comparar/remover sufixo.
      host = request.host.downcase

      if platform_host?(host)
        Current.tenant = nil
      else
        slug = tenant_slug_from_host(host)
        Current.tenant = slug && Tenant.find_by(slug: slug)
        render_not_found unless Current.tenant
      end
    end

    # Hosts que NÃO são de tenant: o host da plataforma e, apenas em
    # desenvolvimento/teste, localhost (conveniência de dev — em produção um
    # Host: localhost desconhecido tem que dar 404, não o índice).
    def platform_host?(host)
      host == Rails.configuration.x.platform_host ||
        (Rails.env.local? && host.in?(%w[localhost 127.0.0.1 0.0.0.0]))
    end

    # {slug}.<PLATFORM_HOST> é o preview padrão (SPEC §3); {slug}.localhost é
    # o fallback offline do SPEC §3 (o config.hosts default do Rails dev já
    # libera ".localhost"). Hosts de produção usam só o PLATFORM_HOST.
    def tenant_slug_from_host(host)
      suffixes = [ ".#{Rails.configuration.x.platform_host}" ]
      suffixes << ".localhost" if Rails.env.local?
      suffixes.each do |suffix|
        candidate = host.delete_suffix(suffix)
        return candidate unless candidate == host
      end
      nil
    end

    # Layout dedicado por tenant quando existir (exceção comercial do SPEC §6 —
    # o mecanismo padrão da plataforma é o layout compartilhado + tema por
    # variáveis). Tenant sem layout dedicado cai no compartilhado.
    def tenant_layout
      return "public" unless Current.tenant

      key = "tenants/#{Current.tenant.slug.tr('-', '_')}"
      lookup_context.exists?(key, [ "layouts" ], false) ? key : "public"
    end

    def render_not_found
      render file: Rails.public_path.join("404.html"), layout: false, status: :not_found
    end

    def tenant_preview_url(tenant)
      port = request.port.in?([ 80, 443 ]) ? "" : ":#{request.port}"
      "#{request.scheme}://#{tenant.slug}.#{Rails.configuration.x.platform_host}#{port}"
    end
    helper_method :tenant_preview_url
  end
end
