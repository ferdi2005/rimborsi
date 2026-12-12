namespace :mcp do
  desc "Purge unattached ActiveStorage blobs older than 24 hours and expired MCP idempotency keys"
  task cleanup_orphaned_uploads: :environment do
    CleanupOrphanedUploadsJob.perform_now
  end
end
