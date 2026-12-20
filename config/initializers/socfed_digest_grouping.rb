# frozen_string_literal: true

# SocFed: the notification digest grouped by item.
#
# Bead memberscharter-0ee30e (epic memberscharter-22a2ea, design doc-jax,
# plan doc-fhm). Agreed with the project lead on 10 Oct 2026.
#
# Upstream: decidim-core 0.31.5
#   app/mailers/decidim/notifications_digest_mailer.rb  (#digest_mail)
#   app/views/decidim/notifications_digest_mailer/digest_mail.erb
#   app/presenters/decidim/notification_to_mailer_presenter.rb
#   app/presenters/decidim/notifications_digest_presenter.rb
# and decidim-comments 0.31.5 app/events/decidim/comments/comment_event.rb.
# Re-verify on every Decidim upgrade.
#
# Stock took the first 10 rows of an UNORDERED Notification.where(id:), so
# both the order and the choice of which 10 were arbitrary, and one item
# repeated once per notification. This version:
#   - keeps every stock filter, run per notification BEFORE grouping
#     (email_intro, resource present, can_participate?, hidden, deleted);
#   - groups by item (a comment-vote notification can point at the comment
#     row itself, so a comment maps to its root commentable);
#   - orders groups by latest activity, newest first, and the entries in a
#     group oldest first;
#   - merges notifications for the same comment (comment_created plus
#     comment_by_followed_user), keeping the earlier one;
#   - shows the author's display name and a plain-text excerpt (about 300
#     characters, cut at a word boundary) for the four comment events;
#   - caps the digest at 10 items and 5 entries per item, and shows the stock
#     "see all notifications" link whenever a cap applies, so a full digest
#     stays under Gmail's clipping size. A capped item keeps its 5 NEWEST
#     entries (the project lead, 10 Oct 2026): the newest activity is what put the item
#     at the top, so it must not be the part that is hidden.
# Member text (names, comment text, titles) is escaped by ERB: nothing here
# calls html_safe. Only email_intro keeps the stock HTML, as stock does.
#
# Templates: app/views/decidim/notifications_digest_mailer/digest_mail.erb
# and _harmony_group.html.erb. Copy: config/locales/socfed_digest.en.yml.
# Verify with verify_decidim_emails.rb (checks_digest.rb).
module SocfedDigest
  MAX_GROUPS = 10
  MAX_ENTRIES = 5
  EXCERPT_CHARS = 300
  # The newest this many notifications are read; older ones are left to the
  # "see all notifications" link.
  FETCH_LIMIT = 200

  # CommentUpvotedEvent also includes CommentEvent, but its "author" is the
  # recipient (their own comment was voted on), so it is not listed here and
  # shows its stock intro line instead.
  COMMENT_EVENTS = %w(
    Decidim::Comments::CommentCreatedEvent
    Decidim::Comments::CommentByFollowedUserEvent
    Decidim::Comments::ReplyCreatedEvent
    Decidim::Comments::UserMentionedEvent
  ).freeze

  # Elements whose end separates words when the comment HTML becomes text.
  BLOCK_TAGS = %w(p div li blockquote pre br ol ul h1 h2 h3 h4 h5 h6).freeze

  # entries: the newest max_entries, shown oldest first. comment_count and other_count
  # count every entry in the group, shown or not.
  Group = Data.define(:key, :entries, :hidden_count, :comment_count, :other_count, :latest_at) do
    def first = entries.first
  end
  # groups: the ones shown, newest activity first. total_groups counts all.
  Result = Data.define(:groups, :total_groups, :capped)

  # items respond to created_at, resource_key and comment_id (nil when the
  # entry is not a comment). Plain Ruby, so the harness can test it with fakes.
  def self.group(items, max_groups: MAX_GROUPS, max_entries: MAX_ENTRIES)
    seen = {}
    ordered = items.sort_by(&:created_at).reject do |item|
      next false if item.comment_id.nil?
      next true if seen.key?(item.comment_id)

      seen[item.comment_id] = true
      false
    end
    all = ordered.group_by(&:resource_key).map do |key, list|
      comments = list.count { |i| !i.comment_id.nil? }
      Group.new(key: key, entries: list.last(max_entries), hidden_count: [list.size - max_entries, 0].max,
                comment_count: comments, other_count: list.size - comments, latest_at: list.last.created_at)
    end
    all.sort_by! { |g| [-g.latest_at.to_r, g.key.to_s] }
    shown = all.first(max_groups)
    Result.new(groups: shown, total_groups: all.size,
               capped: all.size > shown.size || shown.any? { |g| g.hidden_count.positive? })
  end

  # Comment HTML to plain text, with a space wherever a block ended.
  def self.plain_text(html)
    fragment = Nokogiri::HTML5.fragment(html.to_s)
    fragment.css(BLOCK_TAGS.join(", ")).each { |node| node.add_next_sibling(Nokogiri::XML::Text.new(" ", fragment.document)) }
    fragment.text.squish
  end

  # One notification, as the digest shows it. The event is the notification's
  # own event_class_instance: the same object the stock filters ask.
  class Item
    include Decidim::TranslatableAttributes

    attr_reader :notification

    def initialize(notification, frequency:, time_zone:)
      @notification = notification
      @frequency = frequency.to_s
      @time_zone = time_zone
    end

    def event = notification.event_class_instance
    def created_at = notification.created_at
    def comment? = COMMENT_EVENTS.include?(notification.event_class)
    # The item the notification is about. A comment-vote notification can
    # point at the comment row; CommentVotedEvent maps it to the root the same
    # way (BaseEvent#resource is private, so this does not ask the event).
    def resource
      res = notification.resource
      res.is_a?(Decidim::Comments::Comment) ? res.root_commentable : res
    end
    def resource_key = [resource.class.base_class.name, resource.id]

    def comment_id
      return unless comment?

      (notification.extra || {}).with_indifferent_access[:comment_id]
    end

    # A plain String; the template escapes it. Deleted accounts show
    # Decidim's deleted-participant text (decidim.profile.deleted).
    def author_name
      return unless comment?

      author = event.author
      return I18n.t("decidim.profile.deleted") if author.nil? || (author.respond_to?(:deleted?) && author.deleted?)

      author.name.to_s
    end

    def full_text
      return unless comment?

      @full_text ||= SocfedDigest.plain_text(event.safe_resource_text)
    end

    def excerpt = full_text&.truncate(EXCERPT_CHARS, separator: " ", omission: "…")
    def trimmed? = full_text.present? && full_text.length > EXCERPT_CHARS
    def intro = event.email_intro
    # For comment events this carries the #comment_<id> anchor.
    def url = event.resource_url
    def item_title = event.resource_title

    # The item itself: comment events add the comment anchor and a commentId
    # query to resource_url, so drop both.
    def item_url
      return event.resource_url unless event.is_a?(Decidim::Comments::CommentEvent)

      uri = URI.parse(event.resource_url)
      uri.fragment = nil
      uri.query = nil
      uri.to_s
    end

    def space_title
      space = resource.try(:participatory_space)
      space && translated_attribute(space.title)
    end

    def time_label
      at = created_at.in_time_zone(@time_zone)
      I18n.l(at, format: @frequency == "weekly" ? I18n.t("socfed_digest.weekly_time_format") : :time_of_day)
    end
  end

  module MailerOverride
    def digest_mail(user, notification_ids)
      with_user(user) do
        @user = user
        @organization = user.organization
        @notifications_digest = Decidim::NotificationsDigestPresenter.new(user)
        frequency = user.notifications_sending_frequency.presence || "daily"
        notifications = Decidim::Notification.where(id: notification_ids)
                                             .order(created_at: :desc, id: :desc).limit(FETCH_LIMIT).to_a.reverse
        # The stock filters, per notification, before grouping.
        items = notifications.filter_map do |notification|
          next unless notification.event_class_instance.respond_to?(:email_intro)
          next unless resource_is_present?(notification)
          next unless notification.can_participate?(@user)
          next if notification.hidden_resource?
          next if notification.deleted_resource?

          Item.new(notification, frequency: frequency, time_zone: @organization.time_zone)
        end
        @notifications = items
        @socfed_digest = SocfedDigest.group(items)
        @socfed_frequency = frequency
        @socfed_date = Time.current.in_time_zone(@organization.time_zone).to_date.yesterday
        @display_see_more_message = @socfed_digest.capped || notification_ids.size > FETCH_LIMIT
        subject = I18n.t("socfed_digest.subject.#{frequency}", default: @notifications_digest.subject)
        mail(to: user.email, subject: subject) if items.any?
      end
    end
  end

  def self.install!
    target = Decidim::NotificationsDigestMailer
    target.prepend(MailerOverride) unless target.ancestors.include?(MailerOverride)
  end
end

Rails.application.config.to_prepare { SocfedDigest.install! }
