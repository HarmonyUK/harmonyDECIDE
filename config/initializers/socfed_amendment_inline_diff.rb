# frozen_string_literal: true

# SocFed: give amendment diffs a readable inline view.
#
# Stock Decidim renders an amendment as the entire old body in red followed by
# the entire new body in green, because the rich-text body is a single line of
# HTML and Diffy diffs line by line. Members could not see what an amendment
# actually proposed. Bead memberscharter-e1efd4.
#
# An emendation's diff is always this "inline" view, which marks only the
# changed words. The "Compare view mode" form (Unified, Side-by-side, and the
# escaped/unescaped HTML select) is not shown for an emendation, and a
# diff-mode parameter in the URL is ignored: those views show the whole body
# twice and were no easier to read (bead memberscharter-36cd73). Version
# history of every other item keeps the stock form and views.
#
# Scoping on the item rather than on the view covers both places Decidim
# renders an amendment diff: the emendation's proposal page, and
# decidim-core/app/views/decidim/amendments/review.html.erb.
#
# Upstream: decidim-core 0.31.5 app/cells/decidim/diff_cell.rb
# Re-verify on every Decidim upgrade.

Rails.application.config.to_prepare do
  Decidim::DiffCell.class_eval do
    # private_method_defined?, NOT method_defined? — these are private, so
    # method_defined? always says false and a second to_prepare pass would
    # alias the already-overridden methods onto themselves and recurse forever.
    unless private_method_defined?(:socfed_emendation?)
      def socfed_emendation?
        item.respond_to?(:emendation?) && item.emendation?
      end

      def socfed_inline_mode?
        socfed_emendation?
      end

      alias_method :socfed_orig_path, :path

      # show.erb renders the view-mode form only when path is present, so a nil
      # path removes the form for an emendation and leaves it everywhere else.
      def path(extra_params)
        return if socfed_emendation?

        socfed_orig_path(extra_params)
      end

      alias_method :socfed_orig_unified_mode?, :unified_mode?

      # attribute.erb routes on this to pick diff_unified over diff_split_full.
      # Claiming "unified" for inline mode means no view template has to change.
      def unified_mode?
        return true if socfed_inline_mode?

        socfed_orig_unified_mode?
      end

      alias_method :socfed_orig_show_html_view_dropdown?, :show_html_view_dropdown?

      # Escaped/unescaped is meaningless for the inline view — it always
      # renders the document — so hide the dropdown rather than offer a no-op.
      def show_html_view_dropdown?
        return false if socfed_inline_mode?

        socfed_orig_show_html_view_dropdown?
      end

      alias_method :socfed_orig_output_unified_diff, :output_unified_diff

      def output_unified_diff(data, format)
        return socfed_orig_output_unified_diff(data, format) unless socfed_inline_mode?

        socfed_inline_diff(data)
      end

      def socfed_inline_diff(data)
        body = Socfed::InlineHtmlDiff.render(data[:old_value], data[:new_value])

        # The stylesheet is inlined deliberately: Decidim regenerates
        # tailwind.config.js on every assets:precompile, so app-level Tailwind
        # additions do not survive a build (see bead memberscharter-45083e).
        preamble = @socfed_diff_styles_emitted ? "" : socfed_inline_diff_styles
        @socfed_diff_styles_emitted = true

        <<~HTML.html_safe
          #{preamble}
          <div class="socfed-inline-diff editor-content">#{body}</div>
        HTML
      end

      def socfed_inline_diff_styles
        <<~HTML
          <style>
            .socfed-inline-diff ins {
              background: #cdebc5;
              text-decoration: none;
              box-shadow: inset 0 -2px 0 #3f8a34;
            }
            .socfed-inline-diff del {
              background: #f6c9c9;
              text-decoration: line-through;
            }
            .socfed-diff-legend {
              display: flex;
              gap: 1.25rem;
              align-items: center;
              margin-bottom: .75rem;
              font-size: .875rem;
            }
            .socfed-diff-legend span::before {
              content: "";
              display: inline-block;
              width: .75rem;
              height: .75rem;
              margin-right: .4rem;
              vertical-align: baseline;
            }
            .socfed-diff-legend .is-del::before { background: #f6c9c9; }
            .socfed-diff-legend .is-ins::before { background: #cdebc5; }
          </style>
          <p class="socfed-diff-legend">
            <span class="is-del">#{ERB::Util.html_escape(t("socfed.diff.legend_removed"))}</span>
            <span class="is-ins">#{ERB::Util.html_escape(t("socfed.diff.legend_added"))}</span>
          </p>
        HTML
      end

      # Restore the visibility the originals had — redefining inside class_eval
      # would otherwise quietly promote them to public. path (and its alias)
      # is public upstream, so it stays public.
      private :socfed_emendation?,
              :socfed_inline_mode?,
              :socfed_inline_diff,
              :socfed_inline_diff_styles,
              :unified_mode?,
              :socfed_orig_unified_mode?,
              :show_html_view_dropdown?,
              :socfed_orig_show_html_view_dropdown?,
              :output_unified_diff,
              :socfed_orig_output_unified_diff
    end
  end
end
