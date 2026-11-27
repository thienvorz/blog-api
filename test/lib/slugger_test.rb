require "test_helper"

class SluggerTest < ActiveSupport::TestCase
  SLUG_FORMAT = /\A[a-z0-9]+(?:-[a-z0-9]+)*\z/

  def slug(text) = Slugger.call(text)

  # --- Vietnamese ------------------------------------------------------------

  test "removes Vietnamese accents" do
    assert_equal "hoc-rails-co-ban", slug("Học Rails cơ bản")
  end

  test "maps đ and Đ to d" do
    assert_equal "duong-di-cua-request", slug("Đường đi của request")
    assert_equal "da-nang", slug("ĐÀ NẴNG")
  end

  test "handles every tone mark on top of other diacritics" do
    assert_equal "tieng-viet-a-a-a-a-a-o-u-y", slug("Tiếng Việt: ắ ằ ẳ ẵ ặ ơ ư ỹ")
  end

  test "works the same for precomposed and decomposed input" do
    precomposed = "Học Rails cơ bản".unicode_normalize(:nfc)
    decomposed = "Học Rails cơ bản".unicode_normalize(:nfd)

    assert_equal slug(precomposed), slug(decomposed)
  end

  # Why Slugger does its own transliteration (see lib/slugger.rb).
  test "Rails' own helpers get Vietnamese wrong" do
    assert_equal "h-c-rails-c-b-n", "Học Rails cơ bản".parameterize
    assert_includes I18n.transliterate("Đường"), "?"
  end

  # --- separators and format ---------------------------------------------------

  test "turns punctuation and symbols into single dashes" do
    assert_equal "ruby-4-0-rails-8-1", slug("Ruby 4.0 & Rails 8.1!")
    assert_equal "rails-api-v2", slug("rails---api__v2")
  end

  test "collapses whitespace and trims the ends" do
    assert_equal "nhieu-khoang-trang", slug("  nhiều   khoảng trắng  ")
    assert_equal "xin-chao", slug("--- Xin chào! ---")
    assert_equal "tab-and-newline", slug("\tTab\nand newline　")
  end

  test "folds compatibility characters" do
    assert_equal "ruby-2026", slug("Ｒｕｂｙ ２０２６")
    assert_equal "file", slug("ﬁle")
  end

  test "always produces lowercase [a-z0-9] words joined by single dashes" do
    [ "Học Rails cơ bản", "Ruby 4.0 & Rails 8.1!", "  nhiều   khoảng trắng  ", "C++ / C# -- và Go?",
      "Ünïcödé Çafé naïve", "日本語 and English", "a" * 200, "từ " * 100 ].each do |text|
      assert_match SLUG_FORMAT, slug(text), text
      assert_operator slug(text).length, :<=, Slugger::MAX_LENGTH, text
    end
  end

  # --- default -----------------------------------------------------------------

  test "falls back to the default when nothing usable is left" do
    [ "🚀🔥✨", "!!! ??? ...", "日本語", "   ", "", nil ].each do |text|
      assert_equal "bai-viet", slug(text), text.inspect
    end
  end

  test "keeps the usable part next to emoji" do
    assert_equal "ra-mat", slug("🚀 Ra mắt 🎉")
  end

  test "drops invalid UTF-8 bytes instead of raising" do
    assert_equal "abc", slug("ab\xFFc".dup.force_encoding(Encoding::UTF_8))
  end

  # --- length ------------------------------------------------------------------

  test "cuts long titles on a word boundary" do
    title = "chương " * 20 # 12 words would be 83 characters

    assert_equal ([ "chuong" ] * 11).join("-"), slug(title)
  end

  test "cuts cleanly when the limit falls between two words" do
    assert_equal "a" * 80, slug("#{"a" * 80} b")
    assert_equal "#{"a" * 78}-b", slug("#{"a" * 78} b c") # the 81st character is the "-" before "c"
  end

  test "cuts a single word longer than the limit hard" do
    assert_equal "a" * 80, slug("a" * 100)
  end

  test "every pattern is linear-time" do
    patterns = Slugger.constants.map { |name| Slugger.const_get(name) }.grep(Regexp)

    assert_not_empty patterns
    patterns.each { |pattern| assert Regexp.linear_time?(pattern), pattern.inspect }
  end
end
