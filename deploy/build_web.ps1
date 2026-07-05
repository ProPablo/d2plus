# Build the browser version of d2plus with love.js.
#
#   powershell -ExecutionPolicy Bypass -File deploy\build_web.ps1
#
# Output: deploy\web-build\  — static files, ready to upload:
#   rsync -av --delete deploy/web-build/ user@vps:/var/www/d2plus/
#
# What it does:
#   1. stages the game code + only the item art the game uses
#      (game_assets/*/Previews, ~2.5MB instead of the full 77MB packs)
#   2. zips it into deploy\game.love
#   3. runs love.js (Davidobot, installed into deploy\.tools on first run)
#      in compatibility mode (-c): no threads, no COOP/COEP headers needed
#   4. patches index.html with the Emscripten websocket config:
#      the game's luasocket TCP connects become ws:// (http page, local dev)
#      or wss:// (https page, production) to the same host:port.

$ErrorActionPreference = "Stop"
$repo = Split-Path -Parent $PSScriptRoot
if (-not (Test-Path (Join-Path $repo "main.lua"))) {
    throw "run this from the d2plus repo (main.lua not found at $repo)"
}
$deploy = Join-Path $repo "deploy"
$stage = Join-Path $deploy ".stage"
$tools = Join-Path $deploy ".tools"
$outDir = Join-Path $deploy "web-build"
$loveFile = Join-Path $deploy "game.love"

# ---- 1. stage ---------------------------------------------------------
Write-Host "== staging game files"
if (Test-Path $stage) { Remove-Item -Recurse -Force $stage }
New-Item -ItemType Directory -Force $stage | Out-Null
Copy-Item (Join-Path $repo "conf.lua") $stage
Copy-Item (Join-Path $repo "main.lua") $stage
Copy-Item -Recurse (Join-Path $repo "src") (Join-Path $stage "src")
Get-ChildItem -Directory (Join-Path $repo "game_assets") | ForEach-Object {
    $previews = Join-Path $_.FullName "Previews"
    if (Test-Path $previews) {
        $dest = Join-Path $stage ("game_assets\" + $_.Name + "\Previews")
        New-Item -ItemType Directory -Force $dest | Out-Null
        Copy-Item (Join-Path $previews "*") $dest -Recurse
    }
}

# ---- 2. zip into game.love -------------------------------------------
Write-Host "== packing game.love"
if (Test-Path $loveFile) { Remove-Item -Force $loveFile }
$zip = Join-Path $deploy "game.zip"
if (Test-Path $zip) { Remove-Item -Force $zip }
Compress-Archive -Path (Join-Path $stage "*") -DestinationPath $zip
Rename-Item $zip "game.love"

# ---- 3. love.js --------------------------------------------------------
# npx's shim is unreliable on some setups; install the package locally once
# and call its entry point with node directly.
$lovejs = Join-Path $tools "node_modules\love.js\index.js"
if (-not (Test-Path $lovejs)) {
    Write-Host "== installing love.js into deploy\.tools (first run only)"
    New-Item -ItemType Directory -Force $tools | Out-Null
    Push-Location $tools
    npm install love.js --no-fund --no-audit
    Pop-Location
}
Write-Host "== running love.js (compatibility mode, 128MB)"
# Build into a scratch dir, then mirror into web-build. (Deleting web-build
# outright fails if a shell or local http server is sitting in it.)
$buildTmp = Join-Path $deploy ".out-tmp"
if (Test-Path $buildTmp) { Remove-Item -Recurse -Force $buildTmp }
node $lovejs $loveFile $buildTmp -t "MECH AUTOBATTLER" -c -m 134217728
if (-not (Test-Path (Join-Path $buildTmp "index.html"))) {
    throw "love.js did not produce an index.html"
}
New-Item -ItemType Directory -Force $outDir | Out-Null
Copy-Item (Join-Path $buildTmp "*") $outDir -Recurse -Force
Remove-Item -Recurse -Force $buildTmp

# ---- 4. patch index.html ----------------------------------------------
Write-Host "== patching Module.websocket into index.html"
$indexPath = Join-Path $outDir "index.html"
$html = Get-Content $indexPath -Raw
$anchor = "var Module = {"
if (-not $html.Contains($anchor)) {
    throw "index.html layout changed: '$anchor' not found; patch by hand"
}
$inject = @"
var Module = {
        websocket: {
          // Emscripten turns the game's TCP sockets into WebSockets. A bare
          // scheme acts as a prefix: connections go to (scheme)host:port/
          // for whatever host:port the game dials (see PROTO.PUBLIC_SERVERS).
          url: (window.location.protocol === 'https:') ? 'wss://' : 'ws://',
          subprotocol: 'binary'
        },
"@
$html = $html.Replace($anchor, $inject)
Set-Content -Path $indexPath -Value $html -Encoding utf8

Remove-Item -Recurse -Force $stage
Write-Host ""
Write-Host "done: $outDir"
Write-Host "local test:   lovec . --server                          (terminal 1)"
Write-Host "              cd deploy\web-build; python -m http.server 8080   (terminal 2)"
Write-Host "              open http://127.0.0.1:8080 and click LOCALHOST (DEV)"
Write-Host "itch.io:      zip the CONTENTS of deploy\web-build (index.html at zip"
Write-Host "              root), upload as an HTML5 game"
