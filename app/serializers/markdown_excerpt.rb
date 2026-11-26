# A short plain-text preview of a Markdown article body, for list views:
#
#   MarkdownExcerpt.call("# Hello\n\nSome **bold** [link](https://x.y).")
#   # => "Hello Some bold link."
#
# Markdown syntax is dropped (link and emphasis text is kept; code blocks,
# images and HTML tags are removed), whitespace is collapsed, and the result is
# cut on a word boundary to at most +length+ characters, "…" included.
#
# The output is plain text, not HTML: it is neither rendered nor sanitized, so
# clients must display it as text. This is a best-effort stripper, not a full
# CommonMark parser. Bodies are user input of up to 50,000 characters, so every
# pattern here must stay linear-time (no backreferences; see the test that
# checks Regexp.linear_time?).
module MarkdownExcerpt
  module_function

  DEFAULT_LENGTH = 200
  OMISSION = "…"

  # Block level, matched against single lines.
  FENCE = /\A {0,3}(`{3,}|~{3,})/
  THEMATIC_BREAK = /\A {0,3}(?:(?:-[ \t]*){3,}|(?:\*[ \t]*){3,}|(?:_[ \t]*){3,})\z/
  SETEXT_UNDERLINE = /\A {0,3}(?:=+|-+)[ \t]*\z/
  REFERENCE_DEFINITION = /\A {0,3}\[[^\[\]\n]+\]:/
  TABLE_DELIMITER = /\A[ \t|:-]*\|[ \t|:-]*\z/
  BLOCKQUOTE = /\A {0,3}(?:>[ \t]?)+/
  LIST_MARKER = /\A[ \t]*(?:[-*+]|\d{1,9}[.)])[ \t]+(?:\[[ xX]\][ \t]+)?/
  HEADING = /\A {0,3}\#{1,6}(?:[ \t]+|\z)/
  CLOSING_HASHES = /[ \t]+#+[ \t]*\z/

  # HTML, matched against the whole text (tags may span lines).
  HTML_COMMENT = /<!--.*?-->/m
  SCRIPT_OR_STYLE = %r{<script\b[^>]*>.*?</script\s*>|<style\b[^>]*>.*?</style\s*>}mi
  AUTOLINK = %r{<((?:https?|ftp)://[^\s<>]*|mailto:[^\s<>]*|[^\s<>@]+@[^\s<>@]+)>}i
  HTML_TAG = %r{<(?:/?[A-Za-z][A-Za-z0-9-]*(?:\s[^<>]*)?/?|![A-Za-z][^<>]*)>}
  # Tags that separate words ("a<br>b" is "a b"); other tags, such as <b> or
  # <a>, are removed without a space so "<b>bold</b>." stays "bold.".
  BLOCK_TAG = %r{\A</?(?:address|article|aside|blockquote|br|dd|details|div|dl|dt|figcaption|figure|footer|h[1-6]|header|hr|li|main|nav|ol|p|pre|section|summary|table|tbody|td|tfoot|th|thead|tr|ul)\b}i

  # Inline, matched against single lines. Brackets and parentheses are
  # excluded from their own contents so a failed match never rescans the line.
  IMAGE = /!\[[^\[\]\n]*\](?:\([^()\n]*\)|\[[^\[\]\n]*\])/
  LINK = /\[([^\[\]\n]*)\](?:\([^()\n]*\)|\[[^\[\]\n]*\])/
  FOOTNOTE_REFERENCE = /\[\^[^\[\]\s]+\]/
  CODE_TICKS = /(?<!\\)`+/
  # Runs of * _ ~ at the edge of a word (emphasis, strong, strikethrough).
  # Inside a word, as in snake_case, they are kept.
  EMPHASIS = /(?<![\p{Alnum}\\])[*_~]+|(?<!\\)[*_~]+(?!\p{Alnum})/
  ESCAPED_PUNCTUATION = /\\([!-\/:-@\[-`{-~])/

  def call(markdown, length: DEFAULT_LENGTH)
    plain_text(markdown).truncate(length, separator: " ", omission: OMISSION)
  end

  # The whole body as plain text on one line, with whitespace collapsed.
  def plain_text(markdown)
    text = without_html(without_fenced_code(markdown.to_s))
    text.each_line(chomp: true).map { |line| strip_inline(strip_block(line)) }.join(" ").squish
  end

  # Drops ``` and ~~~ code blocks, including their content. An unclosed fence
  # runs to the end of the text, as in CommonMark.
  def without_fenced_code(text)
    closing_fence = nil

    text.each_line(chomp: true).filter_map { |line|
      if closing_fence
        closing_fence = nil if line.match?(closing_fence)
        nil
      elsif (match = line.match(FENCE))
        # Closed by the same character, at least as many times.
        closing_fence = /\A {0,3}#{Regexp.escape(match[1][0])}{#{match[1].length},}[ \t]*\z/
        nil
      else
        line
      end
    }.join("\n")
  end

  def without_html(text)
    text
      .gsub(HTML_COMMENT, " ")
      .gsub(SCRIPT_OR_STYLE, " ")
      .gsub(AUTOLINK, '\1')
      .gsub(HTML_TAG) { |tag| tag.match?(BLOCK_TAG) ? " " : "" }
  end

  def strip_block(line)
    return "" if [ THEMATIC_BREAK, SETEXT_UNDERLINE, REFERENCE_DEFINITION, TABLE_DELIMITER ].any? { |pattern| line.match?(pattern) }

    line = line.sub(BLOCKQUOTE, "").sub(LIST_MARKER, "")
    line = line.sub(HEADING, "").sub(CLOSING_HASHES, "") if line.match?(HEADING)
    line = line.tr("|", " ") if line.lstrip.start_with?("|") # table row
    line
  end

  def strip_inline(line)
    line
      .gsub(IMAGE, "")
      .gsub(LINK, '\1')
      .gsub(FOOTNOTE_REFERENCE, "")
      .gsub(CODE_TICKS, "")
      .gsub(EMPHASIS, "")
      .gsub(ESCAPED_PUNCTUATION, '\1')
  end
end
