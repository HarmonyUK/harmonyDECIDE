# frozen_string_literal: true

module Decidim
  module Debates
    # SocFed: the notice to a two-sided debate's followers that its end time has
    # passed. Bead memberscharter-68b1ef (slice 3 of memberscharter-d16883), plan
    # doc-h7j. Published by socfed_debate_end_notices.rb, never by Decidim itself.
    #
    # Upstream: decidim-core 0.31.5 lib/decidim/events/simple_event.rb,
    # modelled on decidim-debates app/events/decidim/debates/close_debate_event.rb.
    # Re-verify on every Decidim upgrade.
    #
    # Unlike CloseDebateEvent there is no resource_text, so the email and the
    # notification carry the debate's title and link but no text from the debate.
    # No roles either: every follower gets the same wording, from
    # decidim.events.debates.socfed_debate_ended in config/locales/socfed_debate_end.en.yml.
    #
    # Delivery passes through socfed_notification_supporter_gate.rb like every other
    # event. The class is looked up by name in Sidekiq jobs, so a deploy or rollback
    # must restart BOTH the app and sidekiq containers.
    class SocfedDebateEndedEvent < Decidim::Events::SimpleEvent
      def event_has_roles?
        false
      end
    end
  end
end
