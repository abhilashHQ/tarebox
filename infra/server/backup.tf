resource "aws_iam_role" "snapshots" {
  name               = "tarebox-snapshots"
  assume_role_policy = data.aws_iam_policy_document.assume["dlm"].json
}

resource "aws_iam_role_policy_attachment" "snapshots" {
  role       = aws_iam_role.snapshots.name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSDataLifecycleManagerServiceRole"
}

# The database, its write-ahead log and .env are on the one disk, so a snapshot is one consistent
# moment and Postgres recovers from it as it would from a power cut.
resource "aws_dlm_lifecycle_policy" "daily" {
  description        = "Daily snapshots of the Tarebox disk"
  execution_role_arn = aws_iam_role.snapshots.arn
  state              = "ENABLED"

  policy_details {
    resource_types = ["VOLUME"]
    target_tags    = { backup = "tarebox-daily" }

    schedule {
      name      = "daily"
      copy_tags = true
      create_rule {
        interval      = 24
        interval_unit = "HOURS"
        times         = ["20:30"]
      }
      retain_rule {
        count = 7
      }
    }
  }

  depends_on = [aws_iam_role_policy_attachment.snapshots]
}
