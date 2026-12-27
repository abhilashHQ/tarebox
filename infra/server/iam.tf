data "aws_iam_policy_document" "assume" {
  for_each = toset(["ec2", "dlm"])
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["${each.key}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "server" {
  name               = "tarebox-server"
  assume_role_policy = data.aws_iam_policy_document.assume["ec2"].json
}

# Only what a Session Manager shell needs. The managed AmazonSSMManagedInstanceCore policy also reads
# every parameter in the account, the fleet's provider keys included.
resource "aws_iam_role_policy" "session_manager" {
  name = "session-manager"
  role = aws_iam_role.server.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = [
        "ssm:UpdateInstanceInformation",
        "ssmmessages:CreateControlChannel",
        "ssmmessages:CreateDataChannel",
        "ssmmessages:OpenControlChannel",
        "ssmmessages:OpenDataChannel",
      ]
      Resource = "*"
    }]
  })
}

resource "aws_iam_instance_profile" "server" {
  name = "tarebox-server"
  role = aws_iam_role.server.name
}
