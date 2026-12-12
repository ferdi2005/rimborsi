class CleanupOrphanedUploadsJob < ApplicationJob
  queue_as :default

  def perform(older_than: 24.hours)
    cutoff = Time.current - older_than

    ActiveStorage::Blob.unattached.where("active_storage_blobs.created_at < ?", cutoff).find_each do |blob|
      blob.purge
    rescue => e
      Rails.logger.error("CleanupOrphanedUploadsJob failed for blob #{blob.id}: #{e.message}")
    end

    McpIdempotencyKey.purge_expired!
  end
end
