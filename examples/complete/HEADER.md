<!--
  Header for the complete example README. Edit this file, then run `just docs`
  (or ./Sort-LdoTerraform.ps1 -IncludeExamples) to regenerate the section between the markers.
  The example's main.tf is embedded into the README automatically (see .terraform-docs.yml).
-->
<div align="center">
  <a href="https://libredevops.org">
    <picture>
      <source media="(prefers-color-scheme: dark)" srcset="https://libredevops.org/assets/libre-devops-white.png">
      <img alt="Libre DevOps" src="https://libredevops.org/assets/libre-devops-black.png" width="200">
    </picture>
  </a>
</div>

# Complete example

Three buckets in a resource group: one that takes server access logs, one encrypted with a key of
your own that writes its logs there, sends its events to Amazon EventBridge and has a lifecycle
rule for each kind of filter, and one with a whole policy of its own. A role holds the module's read
policy for the second bucket and nothing else, and whoever applies the example may assume it. The
environment comes from the Terraform workspace (`terraform.workspace`), not a variable. Run it with
`just e2e complete`, which applies the stack then always destroys it.

`force_destroy = true` is for the example alone, so that a destroy works whatever was put in the
buckets in the meantime. The module warns about it at plan.

A bucket's name is shared by every AWS account, so each name ends in six characters worked out from
the account's id. The KMS key stays pending deletion for 30 days after a destroy, which costs
nothing.

[![Terraform Registry](https://img.shields.io/badge/registry-libre--devops-7B42BC?logo=terraform&logoColor=white)](https://registry.terraform.io/namespaces/libre-devops)
