class Current < ActiveSupport::CurrentAttributes
  # Tenant corrente, resolvido por host no Public::BaseController (SPEC §3).
  # A Fase 1 adicionará Current.user (auth) sobre o mesmo padrão.
  attribute :tenant
end
