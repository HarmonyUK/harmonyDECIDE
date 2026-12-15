# frozen_string_literal: true

# Binned components no longer leave search rows behind, and a stale search row no
# longer takes /search down. memberscharter-3d0629.
#
# Why: on 30 Sep 2026 elections component 154 (The Floor) was unpublished and then
# binned less than a second later. Its 70 search rows stayed. Each of those elections loads, but
# its component is hidden by the bin, so the search card has no engine to link to
# and /search returned 500 to everyone whose term matched (6 and 7 Oct). The rows
# were deleted by hand on 7 Oct. Stock Decidim 0.31.5 has three gaps:
#
# 1. RemoveSearchIndexesJob looks up the organisation through the resource's
#    component. Once the component is in the bin that lookup returns nil and the job
#    fails on every retry. Unpublishing queues the job, so unpublishing and then
#    binning faster than Sidekiq runs it (comp 154) leaves the rows for good.
# 2. Binning a component that is still published queues no clean-up at all:
#    SoftDeleteResource only calls destroy!.
# 3. The search page renders every hit it finds. One hit it cannot link to is a 500
#    for the whole page. A comment hit whose debate or proposal is in the bin fails
#    earlier, in Decidim::Search's own commentable check. Binning a resource removes
#    its own rows but not its comments' rows. On 13 Oct 2026 there were 84 such
#    comment rows (comments 5-8 and 268-269). Only insiders get comment hits like
#    these (socfed_supporter_space_gate.rb), so a matching term was a 500 for them.
#
# The fixes, in the same order:
#
# 1. remove_from_index deletes the resource's rows by type and id, without the
#    organisation lookup. A resource belongs to one organisation, so the rows are
#    the same ones.
# 2. Binning a component runs its manifest's :unpublish hooks, which queue
#    RemoveSearchIndexesJob for its resources. Restoring a component that is
#    published runs its :publish hooks, which index them again. Restoring an
#    unpublished component runs nothing, so its resources stay out of search. On
#    13 Oct 2026 every installed component's publish and unpublish hooks did only
#    this search indexing. The hooks run from the model callbacks, so a bin by
#    destroy or destroy! from the console or a script is covered too (update_column
#    and delete skip callbacks). Binning a space bins its components the same way
#    (components are dependent: :destroy), so it is covered as well. They run after the transaction
#    commits. A hook that raises is logged and does not undo the bin or the
#    restore; fix 3 covers the rows it leaves.
# 3. Decidim::Search drops each hit whose resource, component or space does not
#    load, and each comment hit whose root resource, component or space does not
#    load. The hit count for that resource type goes down by the same number. Only
#    the hits shown are checked, so the count and later pages can still include
#    stale rows. The search card for such a hit has nowhere to link.
#
# Not covered: binning a debate, proposal or other resource still leaves its
# comments' rows; fix 3 hides those hits. Restoring a space does not restore its
# components, and a component restored while its space is still binned is not
# indexed again. Follow-up: memberscharter-245cc4.
#
# To undo: delete this file and restart app and sidekiq.
#
# Verify: decidim-app/verify_search_index_bin.rb in socfed-ops.
module SocfedSearchIndexBin
  # Fix 1. Searchable defines remove_from_index on each searchable class (it is in
  # the concern's included block), so this is prepended to each of them.
  module RemoveFromIndex
    def remove_from_index(searchable)
      searchable.searchable_resources.destroy_all
    end
  end

  # Fix 2.
  module ComponentBin
    extend ActiveSupport::Concern

    included do
      after_destroy :socfed_search_unindex_on_bin
      after_restore :socfed_search_reindex_on_restore
    end

    private

    def socfed_search_unindex_on_bin
      socfed_search_run_hooks(:unpublish)
    end

    def socfed_search_reindex_on_restore
      socfed_search_run_hooks(:publish) if published?
    end

    # Sidekiq jobs are queued at once, not on commit (enqueue_after_transaction_commit
    # is :never on 13 Oct 2026). A re-index job that ran before the restore committed
    # would still see the component binned, find no organisation and do nothing. So
    # the hooks run after the outermost transaction commits, and not at all if it
    # rolls back.
    def socfed_search_run_hooks(event)
      ActiveRecord.after_all_transactions_commit do
        manifest&.run_hooks(event, self)
      rescue StandardError => e
        Rails.logger.error("[SocfedSearchIndexBin] #{event} hooks for component #{id}: #{e.class}: #{e.message}")
      end
    end
  end

  # Fix 3. Decidim::Search#call builds every result list and hands it to broadcast
  # in one method, so the hits are filtered on their way out.
  module SearchResults
    private

    def broadcast(event, *args, **kwargs)
      if event == :ok && args.first.is_a?(Hash)
        args = [SocfedSearchIndexBin.linkable_only(args.first), *args.drop(1)]
      end
      super(event, *args, **kwargs)
    end

    # Stock asks each hit's commentable whether it takes comments, before broadcast.
    # For a comment on a binned resource that raises too. Such a hit is dropped in
    # broadcast, so it is not asked.
    def related_uncommentable_resources?(object)
      return false unless SocfedSearchIndexBin.linkable?(object)

      super
    end
  end

  # results_by_type: { "Decidim::Debates::Debate" => { count:, results: } }. The
  # results are the first four hits of each type, or one page of hits when one type
  # is selected (a Kaminari relation), or an array when stock Decidim has already
  # dropped uncommentable hits.
  #
  # A page keeps the hits that were checked, as a Kaminari array. Filtering the
  # relation instead would refill the page from further down the list with hits
  # nobody checked, and those can be stale too.
  def self.linkable_only(results_by_type)
    results_by_type.transform_values do |section|
      results = section[:results]
      dropped = results.to_a.reject { |resource| linkable?(resource) }
      next section if dropped.empty?

      count = [section[:count] - dropped.size, 0].max
      kept = results.to_a - dropped
      if results.respond_to?(:total_pages)
        kept = Kaminari.paginate_array(kept, limit: results.limit_value, offset: results.offset_value,
                                             total_count: count)
      end
      section.merge(results: kept, count:)
    end
  end

  # False when the search card would have nowhere to link. Any error counts as not
  # linkable: hiding one hit is better than a 500 for the whole page.
  def self.linkable?(resource)
    target = resource.is_a?(Decidim::Comments::Comment) ? resource.root_commentable : resource
    return false if target.nil?
    return true unless target.respond_to?(:component)

    component = target.component
    !component.nil? && !component.participatory_space.nil?
  rescue StandardError => e
    Rails.logger.warn("[SocfedSearchIndexBin] hid #{resource.class.name} #{resource.id}: #{e.class}")
    false
  end

  def self.install!
    Decidim::Searchable.searchable_resources.each_value do |klass|
      klass.prepend(RemoveFromIndex) unless klass.ancestors.include?(RemoveFromIndex)
    end
    Decidim::Component.include(ComponentBin) unless Decidim::Component.ancestors.include?(ComponentBin)
    Decidim::Search.prepend(SearchResults) unless Decidim::Search.ancestors.include?(SearchResults)
  end
end

Rails.application.config.to_prepare do
  SocfedSearchIndexBin.install!
end
