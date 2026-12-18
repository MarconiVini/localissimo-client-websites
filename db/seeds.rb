# Seeds da plataforma (idempotentes).
# Clientes de exemplo — os dois "tenants" de teste do SPEC §3/§15.
TENANTS = [
  {
    name: "Maria Cecília",
    slug: "maria-cecilia",
    tagline: "Confeitaria artesanal — doces feitos com carinho desde 2015"
  },
  {
    name: "Passarelli Burger",
    slug: "passarelli-burger",
    tagline: "Smash burger na brasa — o sabor que virou tradição"
  }
].freeze

TENANTS.each do |attrs|
  Tenant.find_or_create_by!(slug: attrs[:slug]) { |tenant| tenant.assign_attributes(attrs) }
end
