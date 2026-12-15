# frozen_string_literal: true

# Participants in org #6 choose the comments layout when they start a debate
# (bead memberscharter-c9759f).
#
# Stock decidim-debates 0.31.5 offers comments_layout (single_column /
# two_columns) only on the admin debate form, so only official debates could
# use the two-sided layout. This adds the same choice to the public form:
#   Decidim::Debates::DebateForm    comments_layout attribute, read only in org #6
#   Decidim::Debates::CreateDebate  saves it
#   Decidim::Debates::UpdateDebate  saves it while the debate has no comments
#   app/views/decidim/debates/debates/_form.html.erb (overridden in this app)
#   config/locales/socfed_participant_debate_layout.en.yml
#
# Other tenants keep the stock form: the reader returns nil outside org #6.
# nil (or a blank value) means "leave the layout as it is"; stock leaves it
# nil on create, which renders one list.
#
# Once a debate has any comment its layout is fixed, as on the admin form.
# Unlike the admin form's comments_count check, hidden (moderated) and
# deleted comments count too: single-column comments have no side, so after
# a switch to two columns a restored comment would show in neither column.
# The view draws the choice disabled, so the browser sends no value and the
# update keeps the layout. A value sent anyway that differs from the saved
# layout fails validation; UpdateDebate checks for comments again itself.
#
# Re-verify on every Decidim upgrade (stock sha256 of the view is in the
# override's header). install! adds the attribute and its validations only if
# DebateForm has no comments_layout yet: if a new Decidim adds one, the lock
# validation is not registered, so re-check this file then.
#
# A length for two-sided debates (bead memberscharter-dbf5ed, slice 1 of
# memberscharter-d16883; design doc-p3f, plan doc-h7j):
#   DebateForm    socfed_length_days, read only in org #6: 3, 7, 14 or 28 days
#   CreateDebate  two sides: start_time = now, end_time = now + the length
#   UpdateDebate  while running, a longer length moves end_time to start_time
#                 + the length (never past 28 days from the start, never
#                 shorter); one list -> two sides needs a length and starts
#                 now; two sides -> one list clears both times
#   config/locales/socfed_debate_length.en.yml
# Stock then treats the debate as timed: once end_time passes, ongoing? is
# false and accepts_new_comments? stops new comments. A debate is "running"
# when it has both times and has not finished.
#
# Once a debate has ended (end_time passed) its length and layout are locked:
# the view draws the length disabled, and any length or layout change sent
# anyway is refused.
#
# DebateForm#debate is Debate.find_by(id:), and from_params takes id from
# debate[id] or the top level, so a crafted id pointed the form (and the
# re-rendered page) at any debate. In org #6 DebatesController drops those ids
# (create: debate[id] and id; update: debate[id], so the route's id is used).
# CreateDebate and UpdateDebate also check length_error themselves, against
# no debate and the route's debate.
module SocfedParticipantDebateLayout
  LAYOUTS = %w(single_column two_columns).freeze
  LENGTHS = [3, 7, 14, 28].freeze

  # Any comment, including hidden and deleted ones.
  def self.commented?(debate)
    Decidim::Comments::Comment.where(root_commentable: debate).exists?
  end

  # The layout the debate will have after this save. A submitted layout counts
  # only while the debate has no comments (the lock refuses it otherwise).
  def self.layout_after(debate, layout)
    return layout if layout && (debate.nil? || !commented?(debate))

    debate&.comments_layout || "single_column"
  end

  # Two sides, both times set: the length rules apply to it.
  def self.timed_two_sides?(debate)
    debate.present? && debate.two_columns_layout? && debate.start_time.present? && debate.end_time.present?
  end

  # The lengths that end later than the debate's current end, counted from its
  # start. All of them for a debate that has no length yet.
  def self.longer_lengths(debate)
    return LENGTHS unless timed_two_sides?(debate)

    LENGTHS.select { |days| debate.start_time + days.days > debate.end_time }
  end

  # nil when the save is allowed, else the error key under socfed.debate_length.
  # layout: the submitted layout (nil = keep); days: Integer or nil (none chosen);
  # raw: the submitted length string, to refuse values that are not a length.
  def self.length_error(debate, layout, days, raw)
    after = layout_after(debate, layout)
    # An ended debate: a new length or layout would reopen it.
    return :locked if debate&.finished? && (days || raw.present? || after != (debate.comments_layout || "single_column"))
    return nil unless after == "two_columns"
    return :invalid if raw.present? && days.nil?

    if timed_two_sides?(debate)
      return nil if days.nil?
      return :locked if debate.finished?
      return :not_longer unless longer_lengths(debate).include?(days)

      nil
    else
      days ? nil : :required
    end
  end

  # The times to save, or nil to leave them as they are.
  def self.times_for(debate, layout, days, now: Time.current)
    after = layout_after(debate, layout)
    if after == "two_columns"
      return nil if days.nil?
      return { end_time: debate.start_time + days.days } if timed_two_sides?(debate)

      { start_time: now, end_time: now + days.days }
    elsif debate&.two_columns_layout?
      { start_time: nil, end_time: nil }
    end
  end


  module Form
    def comments_layout
      super.presence if socfed_layout_choice?
    end

    def socfed_layout_choice?
      current_organization.respond_to?(:id)
    end

    def socfed_length_days
      super.presence if socfed_layout_choice?
    end

    # The chosen length as an Integer, or nil if none was chosen or it is not
    # one of LENGTHS.
    def socfed_length
      raw = socfed_length_days.to_s
      LENGTHS.find { |days| days.to_s == raw }
    end

    def map_model(debate)
      super
      self.comments_layout = debate.comments_layout || "single_column"
    end

    private

    def socfed_comments_layout_locked
      return if comments_layout.nil? || debate.nil?
      return unless SocfedParticipantDebateLayout.commented?(debate)
      return if comments_layout == (debate.comments_layout || "single_column")

      errors.add(:comments_layout, I18n.t("socfed.participant_debate_layout.locked"))
    end

    def socfed_length_allowed
      return unless socfed_layout_choice?

      key = SocfedParticipantDebateLayout.length_error(debate, comments_layout, socfed_length, socfed_length_days)
      errors.add(:socfed_length_days, I18n.t("socfed.debate_length.#{key}")) if key
    end
  end

  module Create
    private

    def invalid?
      return true if super
      return false unless form.socfed_layout_choice?

      key = SocfedParticipantDebateLayout.length_error(nil, form.comments_layout, form.socfed_length,
                                                       form.socfed_length_days)
      return false unless key

      form.errors.add(:socfed_length_days, I18n.t("socfed.debate_length.#{key}"))
      true
    end

    def attributes
      layout = form.comments_layout
      attrs = layout ? super.merge(comments_layout: layout) : super
      return attrs unless form.socfed_layout_choice?

      times = SocfedParticipantDebateLayout.times_for(nil, layout, form.socfed_length)
      times ? attrs.merge(times) : attrs
    end
  end

  module Update
    private

    # The form checked the length against form.debate, which debate[id] can
    # point at another debate. Check it again against the debate being saved.
    def invalid?
      return true if super
      return false unless form.socfed_layout_choice?

      key = SocfedParticipantDebateLayout.length_error(resource, form.comments_layout, form.socfed_length,
                                                       form.socfed_length_days)
      return false unless key

      form.errors.add(:socfed_length_days, I18n.t("socfed.debate_length.#{key}"))
      true
    end

    def attributes
      layout = form.comments_layout
      attrs = layout && !SocfedParticipantDebateLayout.commented?(resource) ? super.merge(comments_layout: layout) : super
      return attrs unless form.socfed_layout_choice?

      times = SocfedParticipantDebateLayout.times_for(resource, layout, form.socfed_length)
      times ? attrs.merge(times) : attrs
    end
  end

  module Controller
    def create
      socfed_drop_ids(top_level: true)
      super
    end

    def update
      socfed_drop_ids(top_level: false)
      super
    end

    private

    def socfed_drop_ids(top_level:)
      return unless current_organization

      params.delete(:id) if top_level
      params[:debate].delete(:id) if params[:debate].respond_to?(:delete)
    end
  end

  def self.install!
    form = Decidim::Debates::DebateForm
    unless form.attribute_types.key?("comments_layout")
      form.attribute :comments_layout, String
      form.validates :comments_layout, inclusion: { in: LAYOUTS }, allow_nil: true
      form.validate :socfed_comments_layout_locked
    end
    unless form.attribute_types.key?("socfed_length_days")
      form.attribute :socfed_length_days, String
      form.validate :socfed_length_allowed
    end
    form.prepend(Form) unless form <= Form
    Decidim::Debates::CreateDebate.prepend(Create) unless Decidim::Debates::CreateDebate <= Create
    Decidim::Debates::UpdateDebate.prepend(Update) unless Decidim::Debates::UpdateDebate <= Update
    controller = Decidim::Debates::DebatesController
    controller.prepend(Controller) unless controller <= Controller
  end
end

Rails.application.config.to_prepare do
  SocfedParticipantDebateLayout.install!
end
