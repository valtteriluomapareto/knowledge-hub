# frozen_string_literal: true

require "spaceship"
require "digest/md5"

# Fastlane's App Store Connect client only. No signing, binary upload or submission.
class StoreDraft
  class Blocked < StandardError; end

  BUNDLE = "dev.valtteriluoma.knowledgehub"
  LOCALE = "en-US"
  DISPLAY = "APP_IPHONE_67" # Apple's slot for 1320 x 2868 iPhone screenshots
  ROOT = File.expand_path("..", __dir__)

  def initialize(api, app, version, number)
    @api, @app, @version, @number = api, app, version, number
    raise Blocked, "Expected the Uplink app" unless app&.bundle_id == BUNDLE
    raise Blocked, "Enter the tested Xcode Cloud build number" unless number.match?(/\A[1-9][0-9]*\z/)
    @metadata = %i[description keywords marketing_url support_url].to_h do |field|
      [field, File.read("#{__dir__}/metadata/#{LOCALE}/#{field}.txt").chomp]
    end
    @metadata[:whats_new] = self.class.notes(version) unless version == "1.0.0"
    @files = Dir["#{ROOT}/screenshots/appstore/framed/#{LOCALE}/*.png"].sort
    # Match the checksum Apple returns for sourceFileChecksum.
    @checksums = @files.map { |path| Digest::MD5.file(path).hexdigest }
    raise Blocked, "Expected four distinct screenshots" unless @checksums.uniq.length == 4 && @files.length == 4
  end

  def self.notes(version, directory = "#{__dir__}/release_notes")
    file = "#{directory}/#{version}/en-US.txt"
    text = File.file?(file) ? File.read(file).strip : ""
    raise Blocked, "Provide release notes for this version (1–4000 characters)" unless text.length.between?(1, 4000)
    text
  end

  def prepare
    changed = []
    build = candidate
    draft = editable_version
    original_build = draft&.build&.id
    local = localization(draft) if draft
    validate_images(images(local)) if local
    yield if block_given? # Recheck main and CI after all remote reads, before the first write.
    unless draft
      changed << "iOS version"
      @api.post_app_store_version(app_id: @app.id,
        attributes: { platform: "IOS", versionString: @version, releaseType: "MANUAL" })
      draft = editable_version or raise Blocked, "Wait for the new version to appear and retry"
      local = localization(draft)
      validate_images(images(local)) if local
    end

    unless draft.release_type == "MANUAL"
      draft.update(client: @api, attributes: { release_type: "MANUAL" })
      changed << "manual release"
    end
    if local
      changes = @metadata.reject { |key, value| local.public_send(key) == value }
      local.update(client: @api, attributes: changes) unless changes.empty?
      changed.concat(changes.keys)
    else
      changed.concat(@metadata.keys)
      attributes = Spaceship::ConnectAPI::AppStoreVersionLocalization.reverse_attr_mapping(@metadata)
      draft.create_app_store_version_localization(client: @api, attributes: attributes.merge(locale: LOCALE))
    end
    local = verified_metadata(draft)
    changed << "iPhone screenshots" if sync_images(local)
    current = editable_version
    unless current&.id == draft.id && current.release_type == "MANUAL" &&
           [original_build, build.id].include?(current.build&.id) && candidate.id == build.id
      raise Blocked, "The draft or build changed. Inspect App Store Connect before retrying"
    end
    verify_images(verified_metadata(current))
    unless current.build&.id == build.id
      current.select_build(client: @api, build_id: build.id)
      changed << "build"
    end
    result = editable_version
    unless result&.id == draft.id && result.build&.id == build.id && result.release_type == "MANUAL"
      raise Blocked, "Could not verify the selected build and manual release"
    end
    changed
  end

  private

  def candidate
    builds = @app.get_builds(client: @api, filter: { version: @number, "preReleaseVersion.version" => @version },
      includes: "preReleaseVersion").select do |item|
      item.version == @number && item.pre_release_version&.version == @version &&
        item.pre_release_version.platform == "IOS"
    end
    build = builds.first
    unless builds.one? && build.processing_state == "VALID" && build.expired == false
      raise Blocked, "Expected one processed, unexpired iOS build for this version and number"
    end
    # Fastlane's Build model does not expose buildAudienceType.
    raw = @api.get_build(build_id: build.id).body.fetch("data")
    unless raw["id"] == build.id && raw.dig("attributes", "buildAudienceType") == "APP_STORE_ELIGIBLE"
      raise Blocked, "Confirm TestFlight and App Store eligibility in Xcode Cloud"
    end
    build
  end

  def editable_version
    versions = @app.get_app_store_versions(client: @api, filter: { platform: "IOS" }, includes: "build")
    pending = versions.reject do |item|
      item.version_string != @version &&
        %w[READY_FOR_DISTRIBUTION REPLACED_WITH_NEW_VERSION].include?(item.app_version_state)
    end
    return nil if pending.empty?
    draft = pending.first
    unless pending.one? && draft.platform == "IOS" && draft.version_string == @version &&
           draft.app_version_state == "PREPARE_FOR_SUBMISSION"
      raise Blocked, "Resolve the conflicting or non-editable store version in App Store Connect"
    end
    draft
  end

  def localization(draft)
    rows = draft.get_app_store_version_localizations(client: @api, limit: 50).select { |row| row.locale == LOCALE }
    raise Blocked, "Ambiguous en-US listing" if rows.size > 1
    rows.first
  end

  def verified_metadata(draft)
    local = localization(draft)
    unless local && @metadata.all? { |key, value| local.public_send(key) == value }
      raise Blocked, "Could not verify the en-US listing. Check processing and retry"
    end
    local
  end

  def images(local)
    sets = local.get_app_screenshot_sets(client: @api).select { |set| set.screenshot_display_type == DISPLAY }
    raise Blocked, "Ambiguous iPhone screenshot set" if sets.size > 1
    sets.first
  end

  def validate_images(set)
    return [] unless set
    names = @files.map { |path| File.basename(path) }
    photos = set.app_screenshots
    unless photos && photos.all? { |image| image.complete? && names.include?(image.file_name) && image.source_file_checksum }
      raise Blocked, "Wait for processing or resolve incomplete or unmanaged iPhone screenshots manually"
    end
    photos
  end

  def sync_images(local)
    set = images(local) || local.create_app_screenshot_set(client: @api, attributes: { screenshotDisplayType: DISPLAY })
    photos = validate_images(images(local) || raise(Blocked, "Wait for the new screenshot set and retry"))
    return false if photos.map(&:source_file_checksum) == @checksums
    @files.zip(@checksums).each do |path, checksum|
      next if photos.any? { |photo| photo.source_file_checksum == checksum }
      set.upload_screenshot(client: @api, path: path, wait_for_processing: true)
    end
    photos = validate_images(images(local))
    chosen = @checksums.map { |sum| photos.find { |image| image.source_file_checksum == sum } }
    raise Blocked, "Wait for all four screenshots to finish processing and retry" if chosen.include?(nil)
    # Keep every prior image until all four reviewed replacements exist.
    (photos - chosen).each { |image| image.delete!(client: @api) }
    if photos.map(&:id) != chosen.map(&:id)
      set.reorder_screenshots(client: @api, app_screenshot_ids: chosen.map(&:id))
    end
    true
  end

  def verify_images(local)
    return if validate_images(images(local)).map(&:source_file_checksum) == @checksums
    raise Blocked, "Could not confirm the reviewed screenshot content and order"
  end
end

if $PROGRAM_NAME == __FILE__
  version, number = ARGV
  # The workflow supplies only the project version and the tested build number.
  abort "Invalid version or build number" unless version&.match?(/\A[0-9]+\.[0-9]+\.[0-9]+\z/) &&
                                              number&.match?(/\A[1-9][0-9]*\z/)
  # Discard SDK diagnostics, which may contain signed URLs or account data.
  report = STDERR.dup
  STDOUT.reopen(File::NULL, "w")
  STDERR.reopen(File::NULL, "w")
  ENV["VERBOSE"] = "1" # Spaceship logs to the discarded STDOUT instead of a temporary file.
  ENV["SPACESHIP_SCREENSHOT_UPLOAD_TIMEOUT"] = "2" # Minutes to recover an interrupted reservation.
  stage = "authentication"
  begin
    key_id, issuer_id, key = %w[ASC_KEY_ID ASC_ISSUER_ID ASC_KEY_CONTENT_BASE64].map { |name| ENV.delete(name) }
    if [key_id, issuer_id, key].any? { |part| part.to_s.strip.empty? }
      raise StoreDraft::Blocked, "Set the three App Store Connect secrets in the app-store environment"
    end
    api = Spaceship::ConnectAPI
    api.token = api::Token.create(key_id: key_id, issuer_id: issuer_id, key: key, is_key_content_base64: true)
    app = api::App.find(StoreDraft::BUNDLE)
    stage = "build and draft checks"
    changes = StoreDraft.new(api, app, version, number).prepare do
      raise StoreDraft::Blocked, "Recheck the current main commit and its push CI" unless system("scripts/check-release.sh")
      stage = "updating and verifying the draft"
    end
    if ENV["GITHUB_STEP_SUMMARY"]
      File.open(ENV["GITHUB_STEP_SUMMARY"], "a") do |summary|
        summary.puts(changes.empty? ? "Draft already matched." : "Updated #{changes.join(', ')}.")
      end
    end
  rescue StoreDraft::Blocked => error
    report.puts error.message
    exit 1
  rescue StandardError
    report.puts "App Store Connect failed during #{stage}. Check permissions, processing and the editable version, then retry."
    exit 1
  end
end
