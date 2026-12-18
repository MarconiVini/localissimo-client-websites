require "test_helper"

# Resolução de tenant por host (SPEC §3) — a Fase 1 estende este suite para o
# isolamento de acesso cruzado no /admin (cross-tenant = 404).
class TenantResolutionTest < ActionDispatch::IntegrationTest
  test "cada tenant responde no próprio host, com o layout próprio" do
    get "/", headers: { "Host" => "maria-cecilia.lvh.me" }
    assert_response :ok
    assert_match /Maria Cecília/, @response.body
    assert_match /var\(--brand-soft\)/, @response.body

    get "/", headers: { "Host" => "passarelli-burger.lvh.me" }
    assert_response :ok
    assert_match /Passarelli Burger/, @response.body
    assert_match /var\(--bg\)/, @response.body
  end

  test "tenant sem site dedicado cai no template genérico (nunca 500)" do
    get "/", headers: { "Host" => "probe-bar.lvh.me" }
    assert_response :ok
    assert_match /Bar Exemplo/, @response.body
    assert_match /em construção/i, @response.body
  end

  test "host desconhecido dá 404" do
    get "/", headers: { "Host" => "nao-existe.lvh.me" }
    assert_response :not_found
  end

  test "host da plataforma lista os sites" do
    get "/", headers: { "Host" => "lvh.me" }
    assert_response :ok
    assert_match /Maria Cecília/, @response.body
    assert_match /Passarelli Burger/, @response.body
    assert_match /maria-cecilia\.lvh\.me/, @response.body
  end

  test "localhost também mostra o índice (conveniência de dev)" do
    get "/", headers: { "Host" => "localhost" }
    assert_response :ok
    assert_match /Sites hospedados/, @response.body
  end

  test "fallback offline *.localhost resolve o tenant (SPEC §3)" do
    get "/", headers: { "Host" => "maria-cecilia.localhost" }
    assert_response :ok
    assert_match /Maria Cecília/, @response.body
  end

  test "host em maiúsculas resolve (resolução case-insensitive)" do
    get "/", headers: { "Host" => "MARIA-CECILIA.LVH.ME" }
    assert_response :ok
    assert_match /Maria Cecília/, @response.body
  end

  test "subdomínio reservado não vira tenant" do
    get "/", headers: { "Host" => "app.lvh.me" }
    assert_response :not_found
  end
end
