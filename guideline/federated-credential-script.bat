@echo off

az ad app federated-credential create --id 2ccccf36-6187-4408-bde7-9f035c4bcb86 --parameters "{\"name\":\"github-actions-dev\",\"issuer\":\"https://token.actions.githubusercontent.com\",\"subject\":\"repo:ndq3004/terraform-bicep-gitops:environment:dev\",\"audiences\":[\"api://AzureADTokenExchange\"]}"

rem az role assignment create --assignee 2ccccf36-6187-4408-bde7-9f035c4bcb86 --role Contributor --scope /subscriptions/e4fc6826-e464-4087-875c-440c823f5b03
