# frozen_string_literal: true

# SocFed: the schema.org data on an in-person meeting page looks up the town,
# region, postcode and country once per location, through Decidim's own
# geocoding settings, and reuses the answer. Bead memberscharter-08e1bf.
#
# Why: stock Decidim 0.31.5 (SchemaOrgEventMeetingSerializer#geocoder) calls
# the bare Geocoder.search on every render of a meeting with coordinates. That
# skips Decidim::Map's geocoding utility, so the request goes to
# nominatim.openstreetmap.org with Net::HTTP's default User-Agent "Ruby".
# Nominatim refuses it (403) after about 1.9 s. The nil result is not
# memoised, so city, state, postal_code and country each repeat the request:
# about 7.7 s per page view (meeting 108, 10 Nov 2026; meeting 96, online,
# 0.6 s). Each view also sent the meeting's coordinates to OpenStreetMap,
# against its usage policy (identify the application; cache results).
#
# Now: one lookup per coordinate pair, through Decidim::Map.utility(:geocoding)
# (the organisation's provider, with Decidim's User-Agent), cached in
# Rails.cache for 30 days, per locale (the provider answers in the page's
# language). A failed or empty lookup is cached for an hour, so a Nominatim
# outage costs one slow view an hour for each location and cache store, not
# every view. If the organisation has no geocoding configured, or the lookup
# or the cache raises, the address carries the street address only (stock
# behaviour on failure) and the page still renders.
#
# Upstream:
#   decidim-meetings 0.31.5 lib/decidim/meetings/schema_org_event_meeting_serializer.rb
#   decidim-core 0.31.5 lib/decidim/map/geocoding.rb, map/provider/geocoding/osm.rb
# Re-verify on every Decidim upgrade.
#
# Rollback: delete this file and restart app + sidekiq.
module SocfedMeetingSchemaGeocode
  CACHE_VERSION = "v2"
  FOUND_TTL = 30.days
  MISSING_TTL = 1.hour

  Place = Struct.new(:city, :state, :postal_code, :country, keyword_init: true)

  def self.cache_key(latitude, longitude, locale = I18n.locale)
    format("socfed/meeting_schema_geocode/%<version>s/%<locale>s/%<lat>.6f,%<lng>.6f",
           version: CACHE_VERSION, locale: locale, lat: latitude.to_f, lng: longitude.to_f)
  end

  # Returns a Place, or nil when the location cannot be resolved. Never raises:
  # the address parts are optional, so no error here may fail the page.
  def self.place_for(meeting)
    return if meeting.latitude.blank? || meeting.longitude.blank?

    key = cache_key(meeting.latitude, meeting.longitude)
    cached = cache_read(meeting, key)
    return (cached.empty? ? nil : Place.new(**cached)) if cached.is_a?(Hash)

    attributes = lookup(meeting)
    cache_write(meeting, key, attributes)
    attributes.empty? ? nil : Place.new(**attributes)
  rescue StandardError => e
    warn_for(meeting, e)
    nil
  end

  def self.cache_read(meeting, key)
    Rails.cache.read(key)
  rescue StandardError => e
    warn_for(meeting, e)
    nil
  end

  def self.cache_write(meeting, key, attributes)
    Rails.cache.write(key, attributes, expires_in: attributes.empty? ? MISSING_TTL : FOUND_TTL)
  rescue StandardError => e
    warn_for(meeting, e)
  end

  def self.warn_for(meeting, error)
    Rails.logger.warn("[socfed_meeting_schema_geocode] meeting #{meeting.id}: #{error.class}: #{error.message}")
  end

  # Returns a Hash of the four address parts, or {} when nothing was found.
  def self.lookup(meeting)
    utility = Decidim::Map.utility(:geocoding, organization: meeting.organization)
    return {} unless utility

    result = utility.search([meeting.latitude, meeting.longitude]).first
    return {} unless result

    { city: result.city, state: result.state, postal_code: result.postal_code, country: result.country }
  rescue StandardError => e
    warn_for(meeting, e)
    {}
  end

  module Serializer
    private

    def geocoder
      return @socfed_place if defined?(@socfed_place)

      @socfed_place = SocfedMeetingSchemaGeocode.place_for(meeting)
    end
  end

  def self.install!
    target = Decidim::Meetings::SchemaOrgEventMeetingSerializer
    target.prepend(Serializer) unless target.ancestors.include?(Serializer)
  end
end

Rails.application.config.to_prepare do
  SocfedMeetingSchemaGeocode.install!
end
