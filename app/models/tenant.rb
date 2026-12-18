# Um cliente da plataforma — dono de um site (SPEC §4). O slug é a base do
# preview em desenvolvimento ({slug}.lvh.me) e, na Fase 1, ganhará a tabela
# `domains` (hostnames próprios + verificação DNS).
class Tenant < ApplicationRecord
  # Slugs que nunca podem virar tenant — pertencem à plataforma.
  RESERVED_SLUGS = %w[app admin platform www api].freeze

  validates :name, presence: true
  validates :tagline, presence: true
  validates :slug, presence: true,
                   uniqueness: true,
                   format: { with: /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/,
                             message: "só letras minúsculas, números e hífens" },
                   exclusion: { in: RESERVED_SLUGS }
end
