require "test_helper"

class CleanupOrphanedUploadsJobTest < ActiveSupport::TestCase
  test "purges only unattached blobs older than cutoff and expired idempotency keys" do
    old_orphan = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("orphan"),
      filename: "old_orphan.pdf",
      content_type: "application/pdf"
    )
    old_orphan.update_column(:created_at, 48.hours.ago)

    recent_orphan = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("recent"),
      filename: "recent_orphan.pdf",
      content_type: "application/pdf"
    )

    attached_blob = ActiveStorage::Blob.create_and_upload!(
      io: StringIO.new("attached"),
      filename: "attached.pdf",
      content_type: "application/pdf"
    )
    attached_blob.update_column(:created_at, 48.hours.ago)
    expense = reimboursements(:one).expenses.create!(
      purpose: "Attached test",
      date: Date.current,
      amount: 10.0,
      requested_amount: 10.0,
      car: false,
      attachment: attached_blob.signed_id
    )
    assert expense.attachment.attached?

    McpIdempotencyKey.create!(
      user: users(:one),
      tool_name: "add_expense",
      key: "expired",
      response_payload: "{}",
      expires_at: 2.hours.ago
    )

    CleanupOrphanedUploadsJob.perform_now(older_than: 24.hours)

    assert_nil ActiveStorage::Blob.find_by(id: old_orphan.id)
    assert_not_nil ActiveStorage::Blob.find_by(id: recent_orphan.id)
    assert_not_nil ActiveStorage::Blob.find_by(id: attached_blob.id)
    assert_equal 0, McpIdempotencyKey.where(key: "expired").count
  end

  test "config/schedule.yml defines valid sidekiq-cron entries" do
    schedule = YAML.load_file(Rails.root.join("config/schedule.yml"))
    assert_kind_of Hash, schedule
    assert schedule.key?("cleanup_orphaned_uploads")

    schedule.each do |name, entry|
      job = Sidekiq::Cron::Job.new(entry.merge("name" => name, "fetch_missing_args" => false))
      assert job.valid?, "Expected #{name} to be a valid cron job, got errors: #{job.errors.inspect}"
      assert_equal CleanupOrphanedUploadsJob, entry["class"].safe_constantize
      assert_not_nil Fugit.parse(entry["cron"])
    end
  end
end
