# Run after publishing a stable release, then commit docs/latest.json with the website.
$ErrorActionPreference = 'Stop'
$repo = 'QianYuan1437/Dayloom'
$release = gh release view --repo $repo --json tagName,isDraft,isPrerelease | ConvertFrom-Json
if ($LASTEXITCODE -or !$release -or $release.isDraft -or $release.isPrerelease -or
    $release.tagName -cnotmatch '^v[0-9]+\.[0-9]+\.[0-9]+$') {
  throw 'A published stable GitHub release is required.'
}
[ordered]@{
  repository = $repo
  tag_name = $release.tagName
  draft = $false
  prerelease = $false
} | ConvertTo-Json | Set-Content -Encoding utf8NoBOM -LiteralPath (Join-Path $PSScriptRoot '../docs/latest.json')
