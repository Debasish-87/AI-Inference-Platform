output "model_bucket_name" {
  value = aws_s3_bucket.model_bucket.bucket
}

output "model_bucket_arn" {
  value = aws_s3_bucket.model_bucket.arn
}