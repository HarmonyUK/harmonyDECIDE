# frozen_string_literal: true
#
# Guard Decidim's CommentSerializer against a comment whose root_commentable
# resolves to nil.
#
# Background: soft-deleting a Debate (or any commentable) does NOT cascade to
# its comments — the comment rows survive with deleted_at IS NULL while
# `comment.root_commentable` (which honours the default scope) returns nil.
# Decidim::Comments::CommentSerializer#root_commentable_url then does
# `ResourceLocatorPresenter.new(nil).url`, whose #url calls
# `root_resource.organization.host` → NoMethodError: undefined method
# `organization' for nil.
#
# This breaks BOTH the per-user GDPR export (Decidim::DownloadYourDataController
# — the /download_your_data help section runs every serializer over the user's
# own records) AND the sitewide open-data export, for ANY user who has a comment
# on a since-deleted resource. It is a latent decidim-core / decidim-comments
# gap (0.31.5), not a SocFed-specific bug — surfaced here when a test Debate was
# deleted while its comments remained.
#
# Fix: prepend a nil-safe #root_commentable_url that returns "" when there is no
# resolvable root_commentable, instead of crashing the whole export. Applies to
# all tenants (the bug is tenant-agnostic). Discovered/fixed 10 Jul 2026, bead
# memberscharter (see MuninnDB).
#
# Revisit on Decidim upgrade: if a later release guards this upstream, this
# initializer can be removed.
module SocfedCommentExportGuard
  def root_commentable_url
    root = resource.root_commentable
    return "" if root.nil?

    if root.respond_to?(:polymorphic_resource_url)
      root.polymorphic_resource_url({})
    else
      Decidim::ResourceLocatorPresenter.new(root).url
    end
  rescue StandardError
    # Any residual URL-build failure (orphaned component/space, missing
    # organization, etc.) must not abort the user's entire data export.
    ""
  end
end

Rails.application.config.to_prepare do
  Decidim::Comments::CommentSerializer.prepend(SocfedCommentExportGuard)
end
