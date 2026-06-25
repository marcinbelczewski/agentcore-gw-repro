locals {
  name               = "agentcore-gw-repro"
  name_normalized    = replace(local.name, "-", "_")
  package_source_dir = abspath("${path.module}/../dist")
  package_zip_path   = abspath("${path.module}/.terraform/${local.name}.zip")
}