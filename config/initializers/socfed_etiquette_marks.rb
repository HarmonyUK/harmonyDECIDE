# frozen_string_literal: true

# SocFed: Decidim's etiquette check no longer rejects runs of "!" or "?"
# (bead memberscharter-1283f1). Stock decidim-core 0.31.5 refuses any text
# with two or more marks in a row ("!!", "??", "?!"). On 17 Aug 2026 that
# rejected a whole Comms WG amendment over one rhetorical "Have they ever??",
# and an amendment resubmits the full body, so one mark anywhere blocks it.
#
# Decided 7 Oct 2026: relax this everywhere (proposals, amendments, debates,
# meetings), not for amendments only. The other etiquette rules stay: text
# must not be empty, mostly capitals, or start with a lower-case letter.
#
# Both EtiquetteValidator and TranslatedEtiquetteValidator (a subclass) call
# the private validate_marks, so one prepend on the parent covers both.
#
# decidim_awesome 0.14.2 already redefines validate_marks on the class, with
# per-organisation "max marks together" settings. Only proposal forms read
# those settings, so they cannot relax debates or meetings. This prepend sits
# in front of Awesome's version, which makes those two admin settings inert.
#
# Upstream: decidim-core 0.31.5 app/validators/etiquette_validator.rb and
# decidim-decidim_awesome 0.14.2
# app/validators/concerns/decidim/decidim_awesome/etiquette_validator_override.rb
#
# Proof: socfed-ops decidim-app/verify_etiquette_marks.rb (red/green,
# validation only, no writes).

module SocfedEtiquetteMarks
  private

  def validate_marks(_record, _attribute, _value); end
end

Rails.application.config.to_prepare do
  EtiquetteValidator.prepend(SocfedEtiquetteMarks) unless EtiquetteValidator.ancestors.include?(SocfedEtiquetteMarks)
end
