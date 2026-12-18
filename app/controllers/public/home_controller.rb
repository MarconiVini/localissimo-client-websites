# frozen_string_literal: true

module Public
  # Página raiz ("/") com comportamento por host (SPEC §3):
  # tenant → home do cliente; plataforma/localhost → índice dos sites.
  class HomeController < Public::BaseController
    def entry
      if Current.tenant
        @tenant = Current.tenant
        slug = @tenant.slug.tr("-", "_")

        if lookup_context.exists?(slug, [ "public/tenants" ], false)
          render "public/tenants/#{slug}"
        else
          # Tenant sem site dedicado ainda (SPEC §6: o padrão é template
          # compartilhado; página sob medida é exceção). Nunca 500.
          render "public/tenants/generic"
        end
      else
        @tenants = Tenant.order(:name)
        render "public/home/index"
      end
    end
  end
end
