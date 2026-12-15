# frozen_string_literal: true

# SocFed: the admin "Duplicate" on a meeting also copies its agenda (bead
# memberscharter-e1d167). Stock CopyMeeting copies the meeting fields and
# services but never Agenda / AgendaItem, so the weekly Volunteer meetings
# (component 98), which reuse the same agenda every week, had to have it
# rebuilt by hand. A convenor found this on 6 Oct 2026.
#
# The copy is exact, by the user's call (6 Oct): agenda title and visibility,
# and every item's position, duration, title and description, with children
# re-attached to their copied parents. Descriptions specific to the old
# meeting (motion links, the previous-minutes link) come along verbatim; the
# convenor edits what changed. A meeting with no agenda copies as before.
# Orphaned items (parent missing) are not copied, and a warning is logged.
#
# It runs inside CopyMeeting's own transaction, straight after the meeting
# row is created, so a failure here rolls back the whole duplicate. The rows
# are plain creates with no action log entries and no notifications; stock
# CopyMeeting logs only the meeting itself. If machine translation is ever
# switched on (it was off on 6 Oct 2026), each copied row would also enqueue
# a translation job through TranslatableResource, as any agenda save does.
#
# The copied agenda is not re-validated against the new meeting's length.
# The stock agenda form checks total duration <= meeting length on its next
# save, exactly as it would have on the source meeting.
#
# Upstream: decidim-meetings 0.31.5
# app/commands/decidim/meetings/admin/copy_meeting.rb
#
# Proof: socfed-ops decidim-app/verify_copy_meeting_agenda.rb (red/green,
# writes inside a rolled-back transaction).

module SocfedCopyMeetingAgenda
  private

  def copy_meeting!
    result = super
    socfed_copy_agenda!
    result
  end

  def socfed_copy_agenda!
    source = meeting.agenda
    return unless source
    # If a Decidim upgrade starts copying agendas itself, don't make a second.
    return if Decidim::Meetings::Agenda.exists?(decidim_meeting_id: copied_meeting.id)

    agenda = Decidim::Meetings::Agenda.create!(
      meeting: copied_meeting,
      title: source.title,
      visible: source.visible
    )

    items = source.agenda_items.to_a
    copied = socfed_copy_agenda_items!(items.group_by(&:parent_id), nil, agenda, nil)
    return if copied == items.size

    # An item whose parent is missing is unreachable from the top level. The
    # admin agenda form never shows such a row either, so leave it behind.
    Rails.logger.warn("[socfed_copy_meeting_agenda] meeting #{meeting.id}: copied #{copied} of #{items.size} " \
                      "agenda items; the rest have no reachable parent")
  end

  # Depth-first, so every parent row exists before its children point at it.
  # Siblings go in the order the agenda shows them: position, NULLs last (as
  # Postgres sorts them), then id. Returns the number of rows copied.
  def socfed_copy_agenda_items!(items_by_parent, old_parent_id, agenda, new_parent)
    siblings = items_by_parent.fetch(old_parent_id, []).sort_by { |item| [item.position.nil? ? 1 : 0, item.position.to_i, item.id] }
    siblings.sum do |item|
      copy = Decidim::Meetings::AgendaItem.create!(
        agenda:,
        parent: new_parent,
        position: item.position,
        duration: item.duration,
        title: item.title,
        description: item.description
      )
      1 + socfed_copy_agenda_items!(items_by_parent, item.id, agenda, copy)
    end
  end
end

Rails.application.config.to_prepare do
  command = Decidim::Meetings::Admin::CopyMeeting
  command.prepend(SocfedCopyMeetingAgenda) unless command.ancestors.include?(SocfedCopyMeetingAgenda)
end
