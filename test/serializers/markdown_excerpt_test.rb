require "test_helper"

class MarkdownExcerptTest < ActiveSupport::TestCase
  HTML_TAG = %r{</?[A-Za-z!][^>]*>}

  def excerpt(markdown, **options)
    MarkdownExcerpt.call(markdown, **options)
  end

  # --- stripping -------------------------------------------------------------

  test "keeps heading text without the hashes" do
    assert_equal "Title Section Closed", excerpt("# Title\n\n## Section\n\n### Closed ###")
  end

  test "keeps emphasis text without the markers, but keeps underscores inside words" do
    assert_equal "bold italic strong em struck snake_case_name",
                 excerpt("**bold** _italic_ __strong__ *em* ~~struck~~ snake_case_name")
  end

  test "keeps link text and drops the URL" do
    markdown = <<~MD
      Read [the guide](https://guides.rubyonrails.org "Rails Guides") and [the docs][docs].
      Or visit <https://example.com>.

      [docs]: https://api.rubyonrails.org
    MD

    assert_equal "Read the guide and the docs. Or visit https://example.com.", excerpt(markdown)
  end

  test "removes images, including their alt text and images inside links" do
    markdown = "Before ![a diagram](/diagram.png) middle [![build badge](/badge.svg)](https://ci.example) after ![ref image][img]"
    assert_equal "Before middle after", excerpt(markdown)
  end

  test "removes uploaded body images, their placeholder and <img> tags, leaving no image syntax" do
    url = "/rails/active_storage/representations/proxy/eyJfcmFpbHMiOnsiZGF0YSI6NX19--0a1b/eyJfcmFpbHMiOnsiZGF0YSI6e319--2c3d/image.jpg"
    markdown = <<~MD
      Intro ![my holiday photo](#{url}) text.

      ![with a title](#{url} "Title")
      ![angle brackets](<#{url}>)
      ![Uploading…]()
      <img src="#{url}" alt="html image">

      Outro.
    MD

    result = excerpt(markdown)
    assert_equal "Intro text. Outro.", result
    assert_no_match(/!\[|\]\(|<img|active_storage|holiday/, result)
  end

  test "removes fenced code blocks with their content, and keeps inline code text" do
    markdown = <<~MD
      Use `rails new` first.

      ```ruby
      puts "secret"
      ```

      ~~~
      also hidden
      ~~~

      ````
      ```
      a fence inside a longer fence
      ````

      Done.
    MD

    assert_equal "Use rails new first. Done.", excerpt(markdown)
  end

  test "an unclosed code fence hides the rest of the text" do
    assert_equal "Intro", excerpt("Intro\n\n```\ncode\nmore code")
  end

  test "drops blockquote, list, task and table markup and horizontal rules" do
    markdown = <<~MD
      > Quoted
      > > nested

      - one
      * two
      1. three
      2) four
      - [x] done
      - [ ] todo

      ---
      ***

      | Name | Age |
      |------|:---:|
      | Ann  | 30  |
    MD

    assert_equal "Quoted nested one two three four done todo Name Age Ann 30", excerpt(markdown)
  end

  test "honours backslash escapes" do
    assert_equal "*not emphasis* and [not a link]", excerpt("\\*not emphasis\\* and \\[not a link\\]")
  end

  test "contains no HTML tags, and drops script and style contents" do
    markdown = <<~MD
      <div class="note">Inline <b>bold</b><br/>text</div>
      <script>alert("xss")</script><style>body { color: red }</style>
      <img src="x" onerror="alert(1)"> <!-- a comment --> <a
      href="https://example.com">multi-line tag</a>
    MD

    result = excerpt(markdown)

    assert_no_match HTML_TAG, result
    assert_equal "Inline bold text multi-line tag", result
  end

  test "block tags separate words, inline tags do not add spaces" do
    assert_equal "Say hi, then bye now", excerpt("Say <em>hi</em>, then<br>bye<p>now</p>")
  end

  test "keeps a less-than sign that is not part of a tag" do
    assert_equal "1 < 2 and 3 > 2", excerpt("1 < 2 and 3 > 2")
  end

  test "collapses whitespace and line breaks" do
    assert_equal "one two three four", excerpt("  one\n\n\ttwo   three\r\nfour  ")
  end

  test "returns an empty string for nil, blank or markup-only input" do
    assert_equal "", excerpt(nil)
    assert_equal "", excerpt(" \n ")
    assert_equal "", excerpt("```\ncode only\n```\n\n![image](/x.png)")
  end

  # --- truncation ------------------------------------------------------------

  test "returns short text unchanged, without an ellipsis" do
    text = "word " * 39 + "end" # 198 characters
    assert_equal text, excerpt(text)
  end

  test "cuts long text on a word boundary and appends an ellipsis" do
    text = (1..100).map { |i| "word#{i}" }.join(" ")

    result = excerpt(text)
    head = result.delete_suffix("…")

    assert result.end_with?("…")
    assert_operator result.length, :<=, MarkdownExcerpt::DEFAULT_LENGTH
    assert_operator result.length, :>, MarkdownExcerpt::DEFAULT_LENGTH - 10
    assert text.start_with?(head)
    assert_equal " ", text[head.length], "should cut between words, not inside one"
  end

  test "supports a custom length" do
    assert_equal "one two…", excerpt("one two three four", length: 10)
  end

  test "hard-cuts a single word longer than the limit" do
    assert_equal "#{"a" * 199}…", excerpt("a" * 300)
  end

  test "measures the length after stripping, so markup does not use up the limit" do
    markdown = "[word](https://example.com/#{"x" * 100}) " * 50

    result = excerpt(markdown)

    assert_match(/\A(word )+word…\z/, result)
    assert_operator result.length, :>, MarkdownExcerpt::DEFAULT_LENGTH - 10
  end

  # --- safety ----------------------------------------------------------------

  # Bodies are user input of up to 50,000 characters; a backtracking pattern
  # could take seconds per article on crafted input.
  test "every pattern runs in linear time" do
    patterns = MarkdownExcerpt.constants.map { |name| MarkdownExcerpt.const_get(name) }.grep(Regexp)

    assert_not_empty patterns
    patterns.each { |pattern| assert Regexp.linear_time?(pattern), "#{pattern.inspect} is not linear-time" }
  end
end
