# Turns text (an article title; later tag names) into a URL slug:
#
#   Slugger.call("Học Rails cơ bản")      # => "hoc-rails-co-ban"
#   Slugger.call("Đường đi của request")  # => "duong-di-cua-request"
#   Slugger.call("🚀🔥")                  # => "bai-viet"
#
# The result is lowercase [a-z0-9-] only, with no leading, trailing or doubled
# "-", at most MAX_LENGTH characters (cut on a word boundary), and never empty
# (DEFAULT when nothing usable is left).
#
# Accents are removed with Unicode NFKD decomposition: a letter splits into its
# base letter plus combining marks ("ắ" -> "a" + breve + acute), and the marks
# are dropped. "đ"/"Đ" have no decomposition (đ is its own letter, not d plus a
# mark), so they are mapped by hand. Don't replace this with String#parameterize
# or I18n.transliterate: they turn "Học" into "h-c" / "H?c" (see the tests).
#
# Titles have no length limit, so every pattern must stay linear-time (the test
# checks Regexp.linear_time? on each constant).
module Slugger
  module_function

  MAX_LENGTH = 80
  DEFAULT = "bai-viet"

  COMBINING_MARKS = /\p{Mn}+/
  SEPARATORS = /[^a-z0-9]+/
  EDGE_DASHES = /\A-+|-+\z/
  LAST_PARTIAL_WORD = /-[^-]*\z/

  def call(text)
    slug = text.to_s.scrub("")
      .unicode_normalize(:nfkd)
      .gsub(COMBINING_MARKS, "")
      .tr("đĐ", "dd")
      .downcase
      .gsub(SEPARATORS, "-")
      .gsub(EDGE_DASHES, "")

    truncate(slug).presence || DEFAULT
  end

  # Cuts +slug+ to MAX_LENGTH, dropping a word that would be cut in half. A
  # single word longer than MAX_LENGTH is cut hard.
  def truncate(slug)
    return slug if slug.length <= MAX_LENGTH
    return slug[0, MAX_LENGTH] if slug[MAX_LENGTH] == "-" # the cut falls between words

    # No "-" in the head (one long word) means no match: the hard cut stays.
    slug[0, MAX_LENGTH].sub(LAST_PARTIAL_WORD, "")
  end
end
