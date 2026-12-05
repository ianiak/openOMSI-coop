param([string]$Source = 'C:\OpenOMSI-dev')
$ErrorActionPreference = 'Stop'
$root = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Set-Location $root
$base = 'a0d21fcb005ab2f93e0701429262a6da8a0ae1d1'
$head = (git rev-parse HEAD).Trim()
if ($LASTEXITCODE -ne 0 -or $head -ne $base) { throw 'Use um clone novo no commit base indicado.' }
$branch = (git branch --show-current).Trim()
if ($branch -ne 'cooperativo') { throw 'Use a branch cooperativo.' }
if (git status --porcelain --untracked-files=no) { throw 'Clone com alteracoes rastreadas; nao vou sobrescrever.' }
if ((Resolve-Path $Source).Path -eq $root) { throw 'Origem e destino devem ser diferentes.' }
$paths = @(Get-Content (Join-Path $PSScriptRoot 'import-files.txt') | Where-Object { $_.Trim() })
$missing = @($paths | Where-Object { !(Test-Path -LiteralPath (Join-Path $Source $_) -PathType Leaf) })
if ($missing.Count) { $missing | Write-Host; throw 'Arquivos ausentes na origem. Nenhuma copia feita.' }
foreach ($p in $paths) {
    $dest = Join-Path $root $p
    New-Item -ItemType Directory -Path (Split-Path $dest) -Force | Out-Null
    Copy-Item -LiteralPath (Join-Path $Source $p) -Destination $dest -Force
}
# Stage only explicitly selected project files. No push, no commit.
& git add -- @paths
if ($LASTEXITCODE -ne 0) { throw 'git add falhou.' }
& git add -- .github/workflows/cooperativo.yml coop-ci/import.ps1 coop-ci/import-files.txt coop-ci/README.md
if ($LASTEXITCODE -ne 0) { throw 'git add falhou.' }
git diff --cached --stat
Write-Host 'Revise os arquivos e as licencas antes de commit/push. Nenhum arquivo foi enviado.'
