# Provider settings for the LocalStack target (passed with -var-file by CI).
target = {
  name              = "localstack"
  emulator          = true
  endpoint_url      = "http://127.0.0.1:4566"
  s3_use_path_style = true
}
