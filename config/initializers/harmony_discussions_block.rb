# frozen_string_literal: true

# The Discussions block for the home page: one row per debates board the viewer
# can see (design doc-jw4, plan doc-9ma task 2). Stock Decidim has no home page
# block for debates. Admins add it under Settings > Homepage; the
# harmony:homepage:arrange task puts it in place.
Rails.application.config.to_prepare do
  next if Decidim.content_blocks.for(:homepage).any? { |manifest| manifest.name == :harmony_discussions }

  Decidim.content_blocks.register(:homepage, :harmony_discussions) do |content_block|
    content_block.cell = "harmony/content_blocks/discussions"
    content_block.public_name_key = "harmony.content_blocks.discussions.name"
  end
end
