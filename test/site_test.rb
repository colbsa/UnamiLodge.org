require "cgi"
require "date"
require "jekyll"
require "minitest/autorun"
require "pathname"
require "yaml"

ROOT = Pathname.new(__dir__).parent
SITE = ROOT.join("_site")

class SiteTest < Minitest::Test
  def test_calendar_events_have_titles
    events = YAML.safe_load_file(ROOT.join("_data/events.yml"), permitted_classes: [Date])

    events.each_with_index do |event, index|
      refute_empty event.fetch("title").to_s.strip, "calendar event #{index + 1} needs a title"
    end
  end

  def test_calendar_events_are_unique
    events = YAML.safe_load_file(ROOT.join("_data/events.yml"), permitted_classes: [Date])
    duplicates = events.group_by { |event| [event.fetch("title").strip.downcase, event.fetch("date").to_s] }
      .select { |_key, matches| matches.length > 1 }.keys

    assert_empty duplicates, "duplicate calendar events: #{duplicates.inspect}"
  end

  def test_calendar_dates_are_valid_and_ordered
    events = YAML.safe_load_file(ROOT.join("_data/events.yml"), permitted_classes: [Date])

    events.each do |event|
      start_date = Date.iso8601(event.fetch("date").to_s)
      end_date = Date.iso8601((event["date-end"] || event.fetch("date")).to_s)

      assert_operator end_date, :>=, start_date, "#{event.fetch('title')}: end date precedes start date"
    rescue Date::Error
      flunk "#{event.fetch('title')}: invalid calendar date (#{event['date'].inspect}, #{event['date-end'].inspect})"
    end
  end

  # Minutes are hosted on Google Drive (script/minutes/README.md); the data file must hold
  # unique meetings, each with a Drive link, and no document may be committed to the repo.
  def test_reports_minutes_data_is_valid_and_unique
    minutes = YAML.safe_load_file(ROOT.join("_data/reports.yml")).fetch("minutes") || []
    keys = minutes.map { |m| [m.fetch("date"), m.fetch("body")] }

    assert_equal keys.uniq, keys, "duplicate minutes entries"
    minutes.each do |meeting|
      Date.iso8601(meeting.fetch("date"))
      assert_match %r{\Ahttps://(drive|docs)\.google\.com/}, meeting.fetch("minutes")
      (meeting["attachments"] || []).each do |a|
        refute_empty a.fetch("title").to_s.strip, "attachment needs a title for #{meeting['date']}"
        assert a["omitted"] ^ a.key?("url"), "#{a['title']}: needs exactly one of url or omitted"
        assert_match %r{\Ahttps://(drive|docs)\.google\.com/}, a["url"] if a.key?("url")
      end
    end
  end

  def test_no_minutes_documents_are_committed
    refute ROOT.join("files/minutes").exist?, "files/minutes must not be committed; host on Drive"
  end

  def test_main_navigation_links_to_reports_page
    html = SITE.join("index.html").read

    assert_includes html, 'href="/reports">Reports & Minutes</a>'
    assert SITE.join("reports/index.html").file?, "nav links to /reports but the page is missing"
  end

  # Catch a missing publications link or a permalink that leaves it pointing to a 404.
  def test_history_links_to_publications_page
    html = SITE.join("history/index.html").read

    assert html.include?('href="/history/publications/"'), "Lodge History is missing the publications link"
    assert_file SITE.join("history/publications/index.html")
  end

  # Catch literal Markdown when a publication article stops rendering its contents.
  def test_publication_entries_render_markdown
    html = SITE.join("history/publications/index.html").read
    entries = html.scan(%r{<article class="history-publication">(.*?)</article>}m).flatten

    refute_empty entries, "publication catalog has no entries"
    entries.each do |entry|
      assert_match(/<h3\b/, entry, "publication title did not render as a heading")
      assert_match(/<p class="history-publication-author">\s*<strong>Author: /, entry)
    end
    assert_match(%r{<strong>Link:</strong>\s*<a href="}, entries.join("\n"), "ordering link did not render")
  end

  def test_reports_page_lists_minutes
    html = SITE.join("reports/index.html").read
    minutes = YAML.safe_load_file(ROOT.join("_data/reports.yml")).fetch("minutes") || []

    assert_includes html, "Lodge Executive Committee Minutes"
    minutes.each { |m| assert_includes html, m.fetch("minutes"), "link for #{m['date']} missing" }
    refute_match(/\{[{%]/, html, "reports page has unrendered Liquid")
  end

  def test_chapter_page_identifiers_are_unique
    chapters = YAML.safe_load_file(ROOT.join("_data/chapters.yml"), aliases: true)
    identifiers = chapters.map { |chapter| sanitize_filename(chapter.fetch("email")) }

    refute_includes identifiers, "", "chapter page identifiers must not be empty"
    assert_equal identifiers.uniq, identifiers, "duplicate chapter identifiers overwrite generated pages"
  end

  def test_core_pages_are_generated
    %w[
      index.html
      news/index.html
      search/index.html
      chapters/find/index.html
      contact/index.html
      sitemap.xml
    ].each do |path|
      assert_file SITE.join(path)
    end
  end

  def test_generated_chapter_pages_match_chapter_data
    chapters = YAML.safe_load_file(ROOT.join("_data/chapters.yml"), aliases: true)

    chapters.each do |chapter|
      slug = sanitize_filename(chapter.fetch("email"))
      page = SITE.join("chapters/#{slug}/index.html")

      assert_file page
      assert_includes page.read, CGI.escapeHTML(chapter.fetch("chapter-name"))
    end
  end

  def test_news_posts_have_unique_generated_slugs
    slugs = Hash.new { |hash, key| hash[key] = [] }

    post_files.each do |post|
      slug = news_output_slug_for(post)
      slugs[slug] << post.relative_path_from(ROOT).to_s
    end

    duplicates = slugs.select { |_slug, files| files.length > 1 }
    assert_empty duplicates, "duplicate /news/:title/ slugs would overwrite output pages: #{duplicates.inspect}"
  end

  def test_news_post_output_pages_exist
    post_files.each do |post|
      assert_file SITE.join("news/#{news_output_slug_for(post)}/index.html")
    end
  end

  def test_news_post_image_references_exist
    missing = []

    post_files.each do |post|
      data = front_matter(post)

      thumbnail = data["thumbnail"]
      if thumbnail.to_s.strip.empty?
        missing << "#{post.relative_path_from(ROOT)}: missing thumbnail"
      elsif !ROOT.join("img/posts/thumbs/#{thumbnail}").file?
        missing << "#{post.relative_path_from(ROOT)}: missing thumbnail file #{thumbnail}"
      end

      banner = data["banner"]
      if banner && !ROOT.join("img/posts/banners/#{banner}").file?
        missing << "#{post.relative_path_from(ROOT)}: missing banner file #{banner}"
      end
    end

    assert_empty missing
  end

  def test_picture_tag_outputs_are_generated
    logo_outputs = Dir[SITE.join("generated/img/logo-300-*").to_s]
    thumbnail_outputs = Dir[SITE.join("generated/img/posts/thumbs/*").to_s]

    refute_empty logo_outputs, "expected jekyll_picture_tag to generate logo output"
    assert_operator thumbnail_outputs.length, :>, 25
  end

  def test_key_pages_do_not_contain_unrendered_liquid
    %w[
      index.html
      news/index.html
      chapters/badenpowell/index.html
    ].each do |path|
      html = SITE.join(path).read

      assert_nil html.match(/{{/), "#{path} contains unrendered Liquid output"
      assert_nil html.match(/{%/), "#{path} contains unrendered Liquid tag"
    end
  end

  def test_search_page_renders_index_and_dependencies
    html = SITE.join("search/index.html").read

    assert_includes html, "window.store"
    assert_includes html, "lunr.min.js"
    assert_includes html, "assets/custom/js/search"
  end

  private

  def assert_file(path)
    assert path.file?, "expected #{path.relative_path_from(ROOT)} to exist"
  end

  def post_files
    Dir[ROOT.join("_posts/news/*.md")].map { |path| Pathname.new(path) }.sort
  end

  def front_matter(path)
    content = path.read
    match = content.match(/\A---\s*\n(.*?)\n---\s*\n/m)
    return {} unless match

    YAML.safe_load(match[1], permitted_classes: [Date, Time], aliases: true) || {}
  end

  def news_output_slug_for(path)
    title = path.basename(".md").to_s.sub(/\A\d{4}-\d{2}-\d{2}-/, "")
    Jekyll::Utils.slugify(title, mode: "pretty", cased: true)
  end

  def sanitize_filename(name)
    return name.to_s if name.is_a?(Integer)

    name.tr(
      "ÀÁÂÃÄÅàáâãäåĀāĂăĄąÇçĆćĈĉĊċČčÐðĎďĐđÈÉÊËèéêëĒēĔĕĖėĘęĚěĜĝĞğĠġĢģĤĥĦħÌÍÎÏìíîïĨĩĪīĬĭĮįİıĴĵĶķĸĹĺĻļĽľĿŀŁłÑñŃńŅņŇňŉŊŋÑñÒÓÔÕÖØòóôõöøŌōŎŏŐőŔŕŖŗŘřŚśŜŝŞşŠšſŢţŤťŦŧÙÚÛÜùúûüŨũŪūŬŭŮůŰűŲųŴŵÝýÿŶŷŸŹźŻżŽž",
      "AAAAAAaaaaaaAaAaAaCcCcCcCcCcDdDdDdEEEEeeeeEeEeEeEeEeGgGgGgGgHhHhIIIIiiiiIiIiIiIiIiJjKkkLlLlLlLlLlNnNnNnNnnNnNnOOOOOOooooooOoOoOoRrRrRrSsSsSsSssTtTtTtUUUUuuuuUuUuUuUuUuUuWwYyyYyYZzZzZz"
    ).downcase.strip.gsub(" ", "-").gsub(/[^\w.-]/, "")
  end
end
