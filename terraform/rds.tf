# MySQL for the app. This is what removes the per-task split: every task reads
# and writes the same database, so desired_count no longer changes behaviour.
#
# Tasks run in the public subnets (they need egress to ECR); the database lives
# in the private subnets and is never publicly reachable. The two are in the
# same VPC, so the task -> DB path is a local route with no NAT involved.

resource "aws_db_subnet_group" "main" {
  name       = "${var.project}-db"
  subnet_ids = aws_subnet.private[*].id

  tags = { Name = "${var.project}-db" }
}

# Only the tasks may speak to the database, and only on 3306.
resource "aws_security_group" "db" {
  name        = "${var.project}-db"
  description = "MySQL, reachable only from the tasks"
  vpc_id      = aws_vpc.main.id

  ingress {
    description     = "MySQL from the service tasks"
    from_port       = 3306
    to_port         = 3306
    protocol        = "tcp"
    security_groups = [aws_security_group.service.id]
  }

  tags = { Name = "${var.project}-db" }
}

resource "aws_db_instance" "main" {
  identifier     = "${var.project}-db"
  engine         = "mysql"
  engine_version = "8.4"
  instance_class = var.db_instance_class

  # Single-AZ: a standby in a second AZ doubles the cost, which is not worth it
  # here. Multi-AZ is a one-word change if this ever matters.
  multi_az = false

  allocated_storage = 20
  storage_type      = "gp3"
  storage_encrypted = true

  db_name  = "phlaude"
  username = "phlaude"

  # RDS generates the password, rotates it, and keeps it in Secrets Manager.
  # Nothing sensitive is ever written into tfstate or the task definition.
  manage_master_user_password = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [aws_security_group.db.id]

  publicly_accessible = false

  # Cost-conscious settings: no final snapshot to leak on destroy, no deletion
  # guard, short backup window. A production environment flips all three.
  skip_final_snapshot     = true
  deletion_protection     = false
  backup_retention_period = var.db_backup_retention_days

  apply_immediately = true
}
