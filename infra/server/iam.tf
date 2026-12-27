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

resource "aws_iam_role_policy_attachment" "session_manager" {
  role       = aws_iam_role.server.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# The managed policy above can also read every parameter in the account, the fleet's provider keys
# included. Session Manager doesn't need that.
resource "aws_iam_role_policy" "no_parameters" {
  name = "no-parameters"
  role = aws_iam_role.server.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Deny"
      Action = [
        "ssm:GetParameter",
        "ssm:GetParameters",
        "ssm:GetParametersByPath",
        "ssm:GetParameterHistory",
      ]
      Resource = "*"
    }]
  })
}

resource "aws_iam_instance_profile" "server" {
  name = "tarebox-server"
  role = aws_iam_role.server.name
}
