# frozen_string_literal: true

require "minitest/autorun"
require "tmpdir"
require_relative "prepare"

# Drive the actual Fastlane model methods against synthetic, in-memory responses.
class DraftFixture
  API = Spaceship::ConnectAPI
  attr_reader :writes, :app, :draft, :build, :listing, :set, :other
  attr_accessor :audience, :fail_upload, :duplicate, :exists, :ignore_order, :ignore_build

  attr_accessor :missing_listing, :missing_set, :ignore_metadata

  def initialize
    @writes = []
    @app = API::App.new("app", bundle_id: "dev.valtteriluoma.knowledgehub")
    @build = API::Build.new("candidate", version: "17", processing_state: "VALID", expired: false,
      pre_release_version: API::PreReleaseVersion.new("train", version: "1.0.0", platform: "IOS"))
    @audience = "APP_STORE_ELIGIBLE"
    @draft = API::AppStoreVersion.new("draft", version_string: "1.0.0", platform: "IOS",
      app_version_state: "PREPARE_FOR_SUBMISSION", release_type: "MANUAL")
    @exists = true
    @listing = API::AppStoreVersionLocalization.new("listing", locale: "en-US", promotional_text: "Leave me")
    @other = API::AppScreenshotSet.new("tablet", screenshot_display_type: "APP_IPAD_PRO_3GEN_129")
    @set = API::AppScreenshotSet.new("phone", screenshot_display_type: "APP_IPHONE_67", app_screenshots: [])
    fixture = self
    @set.define_singleton_method(:upload_screenshot) do |path:, **|
      fixture.upload(path)
    end
  end

  def get_builds(filter:, includes:, **)
    raise unless filter[:app] == "app" && filter[:version] == "17" && includes == "preReleaseVersion"
    self
  end

  def all_pages = [self]
  def to_models = duplicate ? [build, build] : [build]
  def get_build(build_id:) = self
  def body = { "data" => { "id" => build.id, "attributes" => { "buildAudienceType" => audience } } }

  def get_app_store_versions(app_id:, includes:, **)
    raise unless app_id == app.id && includes == "build"
    rows = exists ? [draft] : []
    page = Object.new
    page.define_singleton_method(:to_models) { rows }
    page.define_singleton_method(:all_pages) { [self] }
    page
  end

  def post_app_store_version(app_id:, attributes:)
    raise unless app_id == app.id && attributes == { platform: "IOS", versionString: "1.0.0", releaseType: "MANUAL" }
    writes << :create
    @exists = true
    [draft]
  end

  def patch_app_store_version(app_store_version_id:, attributes:)
    raise unless app_store_version_id == draft.id && attributes == { "releaseType" => "MANUAL" }
    writes << :manual
    draft.update_attributes(attributes)
    [draft]
  end

  def post_app_store_version_localization(app_store_version_id:, attributes:)
    raise unless app_store_version_id == draft.id && attributes[:locale] == "en-US" &&
                 attributes["marketingUrl"] && attributes["supportUrl"]
    writes << :create_listing
    self.missing_listing = false
    listing.update_attributes(attributes.except(:locale))
    get_app_store_version_localizations(app_store_version_id: draft.id)
  end

  def post_app_screenshot_set(app_store_version_localization_id:, attributes:)
    raise unless app_store_version_localization_id == listing.id &&
                 attributes == { screenshotDisplayType: "APP_IPHONE_67" }
    writes << :create_set
    self.missing_set = false
    get_app_screenshot_sets(app_store_version_localization_id: listing.id)
  end

  def get_app_store_version_localizations(app_store_version_id:, **)
    raise unless app_store_version_id == draft.id
    rows = [API::AppStoreVersionLocalization.new("outside", locale: "fi")]
    rows.unshift(listing) unless missing_listing
    rows.define_singleton_method(:to_models) { self }
    rows
  end

  def patch_app_store_version_localization(app_store_version_localization_id:, attributes:)
    raise unless app_store_version_localization_id == listing.id
    writes << :metadata
    listing.update_attributes(attributes) unless ignore_metadata
  end

  def get_app_screenshot_sets(app_store_version_localization_id:, **)
    raise unless app_store_version_localization_id == listing.id
    rows = [other]
    rows.unshift(set) unless missing_set
    rows.define_singleton_method(:to_models) { self }
    rows
  end

  def upload(path)
    raise IOError if fail_upload && set.app_screenshots.size == 2
    writes << :upload
    image = API::AppScreenshot.new("photo-#{writes.size}", file_name: File.basename(path),
      source_file_checksum: Digest::MD5.file(path).hexdigest, asset_delivery_state: { "state" => "COMPLETE" })
    set.app_screenshots << image
    image
  end

  def patch_app_screenshot_set_screenshots(app_screenshot_set_id:, app_screenshot_ids:)
    raise unless app_screenshot_set_id == set.id
    writes << :order
    set.app_screenshots.sort_by! { |item| app_screenshot_ids.index(item.id) } unless ignore_order
  end

  def get_app_screenshot_set(**) = [set]

  def delete_app_screenshot(app_screenshot_id:)
    writes << :delete
    set.app_screenshots.reject! { |item| item.id == app_screenshot_id }
  end

  def patch_app_store_version_with_build(app_store_version_id:, build_id:)
    raise unless app_store_version_id == draft.id && build_id == build.id
    writes << :attach
    draft.build = build unless ignore_build
    rows = [draft]
    rows.define_singleton_method(:to_models) { self }
    rows
  end
end

class PrepareTest < Minitest::Test
  def prepare
    StoreDraft.new(@client, @client.app, "1.0.0", "17").prepare
  end

  def setup
    @client = DraftFixture.new
  end

  def test_invalid_candidates_have_no_side_effects
    [
      ->(c) { c.app.bundle_id = "another" },
      ->(c) { c.build.version = "18" },
      ->(c) { c.build.pre_release_version.platform = "MAC_OS" },
      ->(c) { c.build.pre_release_version.version = "0.1.0" },
      ->(c) { c.duplicate = true },
      ->(c) { c.build.processing_state = "PROCESSING" },
      ->(c) { c.build.expired = true },
      ->(c) { c.audience = "INTERNAL_ONLY" },
      ->(c) { c.audience = nil },
      ->(c) { c.draft.app_version_state = "IN_REVIEW" },
      ->(c) { c.draft.version_string = "1.1.0" }
    ].each do |change|
      setup
      change.call(@client)
      assert_raises(StoreDraft::Blocked) { prepare }
      assert_empty @client.writes
    end
  end

  def test_create_and_repeat
    @client.exists = false
    assert_equal ["iOS version", :description, :keywords, :marketing_url, :support_url, "iPhone screenshots", "build"], prepare
    assert_equal [:create, :metadata, :upload, :upload, :upload, :upload, :attach], @client.writes
    assert_nil @client.listing.whats_new
    assert_equal "Leave me", @client.listing.promotional_text
    assert_equal "https://valtteriluomapareto.github.io/uplink/support/", @client.listing.support_url
    @client.writes.clear
    assert_empty prepare
    assert_empty @client.writes
  end

  def test_empty_listing_and_screenshot_slot
    @client.missing_listing = @client.missing_set = true
    prepare
    assert_equal [:create_listing, :create_set, :upload, :upload, :upload, :upload, :attach], @client.writes
  end

  def test_existing_automatic_draft
    @client.draft.release_type = "AFTER_APPROVAL"
    prepare
    assert_equal :manual, @client.writes.first
    assert_equal "MANUAL", @client.draft.release_type
  end

  def test_metadata_must_be_verified_before_uploading
    @client.ignore_metadata = true
    assert_raises(StoreDraft::Blocked) { prepare }
    assert_equal [:metadata], @client.writes
  end

  def test_concurrent_build_change
    StoreDraft.new(@client, @client.app, "1.0.0", "17").tap do |draft|
      assert_raises(StoreDraft::Blocked) do
        draft.prepare { @client.draft.build = DraftFixture::API::Build.new("other", version: "23") }
      end
    end
    refute_includes @client.writes, :attach
  end

  def test_resume_after_partial_upload
    @client.fail_upload = true
    assert_raises(IOError) { prepare }
    assert_nil @client.draft.build
    @client.fail_upload = false
    prepare
    assert_equal 4, @client.writes.count(:upload)
    assert_equal :attach, @client.writes.last
  end

  def test_release_notes_are_specific_to_the_requested_version
    Dir.mktmpdir do |dir|
      Dir.mkdir("#{dir}/1.0.1")
      file = "#{dir}/1.0.1/en-US.txt"
      ["  ", "a" * 4001].each do |bad|
        File.write(file, bad)
        assert_raises(StoreDraft::Blocked) { StoreDraft.notes("1.0.1", dir) }
      end
      File.write(file, "Small fixes.\n")
      assert_equal "Small fixes.", StoreDraft.notes("1.0.1", dir)
      assert_raises(StoreDraft::Blocked) { StoreDraft.notes("1.0.2", dir) }
    end
  end

  def test_stale_after_approval
    @client.exists = false
    assert_raises(StoreDraft::Blocked) do
      StoreDraft.new(@client, @client.app, "1.0.0", "17").prepare { raise StoreDraft::Blocked }
    end
    assert_empty @client.writes
  end

  def test_unmanaged_or_processing_images_block_before_writes
    @client.set.app_screenshots << DraftFixture::API::AppScreenshot.new(
      "unknown", file_name: "custom.png", source_file_checksum: "other", asset_delivery_state: { "state" => "COMPLETE" })
    assert_raises(StoreDraft::Blocked) { prepare }
    assert_empty @client.writes
    @client.set.app_screenshots.first.file_name = "01-new-capture.png"
    @client.set.app_screenshots.first.asset_delivery_state = { "state" => "PROCESSING" }
    assert_raises(StoreDraft::Blocked) { prepare }
    assert_empty @client.writes
  end

  def test_replaces_only_after_verifying_all_four_images
    prepare
    @client.draft.build = nil
    @client.set.app_screenshots.first.source_file_checksum = "old"
    @client.writes.clear
    prepare
    assert_equal [:upload, :delete, :order, :attach], @client.writes
    assert_equal 4, @client.set.app_screenshots.size
  end

  def test_bad_order_blocks_attachment
    prepare
    @client.draft.build = nil
    @client.set.app_screenshots.reverse!
    @client.ignore_order = true
    assert_raises(StoreDraft::Blocked) { prepare }
    assert_nil @client.draft.build
  end

  def test_no_success_when_attachment_was_ignored
    @client.ignore_build = true
    assert_raises(StoreDraft::Blocked) { prepare }
  end
end
