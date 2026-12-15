# frozen_string_literal: true

# Sends the "debate has ended" notice to the followers of each two-sided debate
# in the SocFed organisation whose end time has passed. Bead
# memberscharter-68b1ef (slice 3 of memberscharter-d16883), plan doc-h7j.
#
# Runs from sync-runner (job "debate-end-notices", every 15 minutes):
#   cd /srv/socfed/decidim && docker compose exec -T app \
#     bin/rails runner /app/socfed_debate_end_notices.rb
#
# Options (after the script path):
#   --dry-run   find the debates that are due, write nothing, send nothing,
#               print what would be sent
# Any other argument is refused (exit 1), so a typo cannot turn a dry run live.
#
# A debate is due when all of these hold:
#   - it is in organisation 6 (SOCFED_ORG_ID overrides), in a published
#     component of a published space, and it is not trashed or hidden by a
#     moderator;
#   - its layout is two_columns (one-list debates have no end notice);
#   - its end time has passed, at most 7 days ago, and is on or after CUTOFF, when the end-time
#     rules went live (ops #103). Debates that ended before that, such as old
#     admin debates with an end time, get no notice;
#   - it was never closed (stock CloseDebate has already told its followers
#     that it was closed, whether before or after its end time);
#   - it has no row in decidim_socfed_debate_end_notices.
# Each debate gets one notice at most (but see the commit case below). If an
# admin moves the end time forward after the notice, the second end gets no
# notice.
#
# A notice is never more than MAX_LATENESS (7 days) late: a debate whose end
# is older than that is not due (the user's decision, 28 Nov 2026). A debate
# that is not due because it is hidden, or its component or space is
# unpublished, is looked at again on every run, and gets the notice if it
# becomes due within those 7 days. When the job is first enabled, every
# debate that ended since CUTOFF and in the last 7 days is sent in that run:
# check --dry-run first.
#
# For each due debate, in one transaction: insert the notice row, then publish
# the event decidim.events.debates.socfed_debate_ended to debate.followers. As
# in stock CloseDebate, debate.followers includes the followers of the whole
# space. Publishing queues an EventPublisherJob in Sidekiq at once, not on
# commit, because ActiveJob's enqueue_after_transaction_commit is :never in
# this app (config.load_defaults 6.1; the harness checks it in [8c]). If that
# setting changes to :default, the job is queued after the commit, and a
# queueing failure would leave the row and lose the notice. So, today:
#   - if queueing fails (Redis down), the publish raises, the row is rolled
#     back, and the next run tries again;
#   - if the commit fails after the job was queued, or sync-runner's timeout
#     kills the run between the two, the notice is sent and the next run
#     sends it again.
# The due list is not checked again just before each send, so a debate
# hidden or closed in the moment between the lookup and its send still gets
# the notice.
# A run at the same time as another waits on the unique index and sends
# nothing for a debate the other run sent.
# Stock and socfed_notification_supporter_gate.rb decide who gets it: only
# followers who can take part in the space and pass the supporter wall, as
# their notification settings say.
#
# Output: counts and debate ids, never a name or an email address.
#
# Exit codes:
#   0  done (nothing due, or every due debate was sent or, in a dry run, listed)
#   1  refused (an unknown argument), or at least one debate failed (also in
#      a dry run)
#   2  could not look: the organisation was not found or its lookup raised,
#      or the lookup of due debates raised.
#      Never read as clean.
module SocfedDebateEndNotices
  EVENT = "decidim.events.debates.socfed_debate_ended"
  # When slices 1 and 2 went live: docker compose restart app, 27 Nov 2026.
  CUTOFF = Time.utc(2026, 11, 27, 23, 12, 55).freeze
  MAX_LATENESS = 7.days
  USAGE = "usage: socfed_debate_end_notices.rb [--dry-run]"

  # sent: debate ids sent this run. failed: debate ids that raised.
  # skipped: debate ids another run sent first.
  Result = Struct.new(:due, :sent, :failed, :skipped, keyword_init: true)

  def self.stamp
    Time.now.utc.strftime("%Y-%m-%dT%H:%M:%SZ")
  end

  # Returns true for a dry run. Raises ArgumentError for anything else.
  def self.dry_run?(argv)
    args = argv.dup
    dry = !args.delete("--dry-run").nil?
    raise ArgumentError, "unknown arguments #{args.inspect}" unless args.empty?

    dry
  end

  # Harmony's install has one organisation. DECIDIM_ORG_ID picks another for tests.
  def self.org_id
    configured = ENV["DECIDIM_ORG_ID"].to_s
    configured.empty? ? Decidim::Organization.order(:id).pick(:id) : Integer(configured, 10)
  end

  # The due debates, oldest end first. Trashed debates are left out by the
  # default scope (paranoia).
  def self.due(org, now:)
    table = Decidim::Debates::Debate.arel_table
    Decidim::Debates::Debate
      .not_hidden
      .joins(:component)
      .merge(Decidim::Component.published)
      .where(comments_layout: "two_columns")
      .where(end_time: [CUTOFF, now - MAX_LATENESS].max..now)
      .where(table[:closed_at].eq(nil))
      .where.not(id: Socfed::DebateEndNotice.select(:decidim_debates_debate_id))
      .includes(component: :participatory_space)
      # reorder: Decidim::Component's default scope orders by weight, and the
      # merge above would put that first.
      .reorder(:end_time, :id)
      .to_a
      .select do |debate|
        # A trashed space is nil here (paranoia); its debate is not due.
        space = debate.component.participatory_space
        space && space.organization.id == org.id && (!space.respond_to?(:published?) || space.published?)
      end
  end

  # Inserts the row and publishes the event. Returns :sent, or :skipped when
  # another run already holds the row.
  def self.send_notice(debate, now:)
    ActiveRecord::Base.transaction(requires_new: true) do
      Socfed::DebateEndNotice.create!(debate: debate, end_time: debate.end_time, created_at: now)
      Decidim::EventsManager.publish(
        event: EVENT,
        event_class: Decidim::Debates::SocfedDebateEndedEvent,
        resource: debate,
        followers: debate.followers.to_a
      )
    end
    :sent
  rescue ActiveRecord::RecordNotUnique
    :skipped
  end

  def self.run(org, dry_run:, now: Time.current, out: $stdout)
    debates = due(org, now: now)
    out.puts "org #{org.id}: #{debates.size} due" \
             "#{debates.any? ? ": debate #{debates.map(&:id).join(', ')}" : ''}"
    result = Result.new(due: debates.map(&:id), sent: [], failed: [], skipped: [])
    debates.each do |debate|
      if dry_run
        out.puts "  debate #{debate.id}: would send to up to #{debate.followers.count} followers " \
                 "(before the participation and supporter checks)"
        next
      end

      outcome = send_notice(debate, now: now)
      result[outcome] << debate.id
      out.puts "  debate #{debate.id}: #{outcome == :sent ? 'sent' : 'already sent by another run'}"
    rescue StandardError => e
      result.failed << debate.id
      out.puts "  debate #{debate.id}: FAILED #{e.class}"
    end
    result
  end

  def self.main(argv, out: $stdout)
    dry_run = begin
      dry_run?(argv)
    rescue ArgumentError => e
      out.puts "#{USAGE} (#{e.message}): exit 1"
      return 1
    end
    out.puts "=== #{stamp} debate-end-notices #{dry_run ? 'DRY RUN' : 'live'}, cutoff #{CUTOFF.iso8601} ==="

    org = begin
      Decidim::Organization.find_by(id: org_id)
    rescue ArgumentError => e
      out.puts "DECIDIM_ORG_ID is not a number (#{e.message})"
      nil
    rescue StandardError => e
      out.puts "could not look up the organisation (#{e.class})"
      nil
    end
    unless org
      out.puts "could not find the organisation: exit 2"
      return 2
    end

    result = begin
      run(org, dry_run: dry_run, out: out)
    rescue StandardError => e
      out.puts "could not look for due debates (#{e.class}): exit 2"
      return 2
    end

    if dry_run
      out.puts "dry run: nothing written, nothing sent, failed #{result.failed.size}"
      return result.failed.empty? ? 0 : 1
    end
    out.puts "sent #{result.sent.size}, already sent #{result.skipped.size}, failed #{result.failed.size}"
    result.failed.empty? ? 0 : 1
  end
end

# The harness (verify_debate_end_notices.rb) defines this constant to load the
# module without running it.
exit SocfedDebateEndNotices.main(ARGV) unless defined?(SOCFED_DEBATE_END_NOTICES_NO_RUN)
