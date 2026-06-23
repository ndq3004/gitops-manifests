terraform init -input=false -backend-config backend-dev.hcl
terraform plan -destroy -lock=false -out destroy-dev.tfplan -input=false
terraform apply -input=false -lock=false destroy-dev.tfplan


az storage blob lease break --account-name stgitopsdevstateweu --container-name tfstate --blob-name dev/gitops.tfstate