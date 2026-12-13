# Undo LandSandBoat's shared spawn slots (Jan 2026) for chosen zones, so every regular mob has its own spawn again
# (as before the change, and as HorizonXI plays). Written for Anil, 2026-12-13.
#
# A slot is a "- members:" block in data\zones\<zone>\mobs.yaml; only one mob of a block can be up at a time.
# A slot is removed only when every member is NON-aggressive (Anil, 2026-12-13: "only do it for non-aggro mobs", so
# e.g. the Valkurm oasis Snipper / Thread Leech pairs are freed but goblin / ghoul, Snipper / Bogy and elemental slots
# stay and no extra aggressive mobs appear). A mob is aggressive when its spawn entry or its template has
# "aggressive: true"; a member that cannot be looked up counts as aggressive.
# Slots where any member has a chance or cooldown are always KEPT: those are lottery NMs sharing a spawn with their
# placeholders (Valkurm Emperor / Damselfly, Golden Bat / Giant Bat, ...).
# The script always starts from the update's original file (the backup), so changing these rules and running it again
# gives the right result.
#
# A launcher server update overwrites data\zones, so run this again after every update (see ANIL-CHANGES.md).
# The zone list below is the one source of truth; -All does every zone.
#   powershell -ExecutionPolicy Bypass -File unslot.ps1            (the zones in $Zones)
#   powershell -ExecutionPolicy Bypass -File unslot.ps1 -All
# Takes effect at the next server start. Running it twice changes nothing. The update's original of each file is kept in
# C:\XIForeverOffline\backups\unslot\<server commit>\<zone>\mobs.yaml (saved on the first run after an update).
param([switch]$All)

$Zones = @('valkurm_dunes')

$Kit = 'C:\XIForeverOffline'
$ZoneDir = Join-Path $Kit 'server\data\zones'
$version = (Select-String -Path (Join-Path $Kit 'server\VERSION.txt') -Pattern '^commit\s+(\w{10})' |
    Select-Object -First 1).Matches[0].Groups[1].Value
$Backup = Join-Path $Kit "backups\unslot\$version"

$targets = if ($All) { Get-ChildItem $ZoneDir -Directory | ForEach-Object Name } else { $Zones }
$utf8 = New-Object System.Text.UTF8Encoding($false)

foreach ($zone in $targets) {
    $file = Join-Path $ZoneDir "$zone\mobs.yaml"
    if (-not (Test-Path $file)) { Write-Output "$zone : no mobs.yaml"; continue }
    $zb = Join-Path $Backup $zone
    $orig = Join-Path $zb 'mobs.yaml'
    $text = if (Test-Path $orig) { [IO.File]::ReadAllText($orig) } else { [IO.File]::ReadAllText($file) }
    $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }
    $lines = $text -split "\r?\n"

    $start = [Array]::IndexOf($lines, 'slots:')
    if ($start -lt 0) { Write-Output "$zone : no slots"; continue }
    $end = $lines.Length
    for ($i = $start + 1; $i -lt $lines.Length; $i++) {
        if ($lines[$i] -match '^\S') { $end = $i; break }
    }

    # split the section into "- members:" blocks
    $blocks = @(); $cur = $null
    for ($i = $start + 1; $i -lt $end; $i++) {
        if ($lines[$i] -match '^\s*- members:') { if ($cur) { $blocks += , $cur }; $cur = @($lines[$i]) }
        elseif ($cur) { $cur += $lines[$i] }
    }
    if ($cur) { $blocks += , $cur }

    # which mobs are aggressive: templates with "aggressive: true", and spawn entries (by id) with it or with such a template
    $aggroTemplate = @{}; $template = @{}; $aggroId = @{}
    $section = ''; $name = $null
    for ($i = 0; $i -lt $start; $i++) {
        $l = $lines[$i]
        if ($l -match '^(\w+):') { $section = $Matches[1]; $name = $null; continue }
        if ($l -match '^  ([A-Za-z0-9_\-]+):\s*$') { $name = $Matches[1]; continue }
        if (-not $name) { continue }
        if ($section -eq 'templates' -and $l -match '^\s+aggressive:\s*true') { $aggroTemplate[$name] = $true }
        if ($section -eq 'spawns') {
            if ($l -match '^\s+template:\s*(\S+)') { $template[$name] = $Matches[1] }
            if ($l -match '^\s+aggressive:\s*true') { $aggroId[$name] = $true }
        }
    }
    $isAggro = {
        param($id)
        if ($aggroId[$id]) { return $true }
        $t = $template[$id]
        return (-not $t) -or [bool]$aggroTemplate[$t]
    }

    $keep = @(); $removedNames = @()
    foreach ($b in $blocks) {
        $blockText = $b -join "`n"
        $ids = @([regex]::Matches($blockText, '(?m)^\s+(\d+):') | ForEach-Object { $_.Groups[1].Value })
        $lottery = $blockText -match '\b(chance|cooldown)\s*:'
        $aggro = @($ids | Where-Object { & $isAggro $_ }).Count -gt 0
        if ($lottery -or $aggro -or $ids.Count -eq 0) { $keep += , $b }
        else { $removedNames += (($ids | ForEach-Object { $template[$_] }) -join '/') }
    }
    $removed = $blocks.Count - $keep.Count

    if (-not (Test-Path $orig)) {
        New-Item -ItemType Directory -Force $zb | Out-Null
        Copy-Item $file $orig
    }

    $out = New-Object System.Collections.Generic.List[string]
    $out.AddRange([string[]]$lines[0..($start - 1)])
    if ($keep.Count -gt 0) {
        $out.Add('slots:')
        foreach ($b in $keep) { $out.AddRange([string[]]$b) }
    }
    if ($end -lt $lines.Length) { $out.AddRange([string[]]$lines[$end..($lines.Length - 1)]) }
    # keep the file's final newline as it was
    while ($out.Count -gt 0 -and $out[$out.Count - 1] -eq '') { $out.RemoveAt($out.Count - 1) }
    if ($text.EndsWith("`n")) { $out.Add('') }
    [IO.File]::WriteAllText($file, ($out -join $nl), $utf8)
    $summary = ($removedNames | Group-Object | ForEach-Object { "$($_.Count)x $($_.Name)" }) -join ', '
    Write-Output "$zone : freed $removed shared spawns ($summary), kept $($keep.Count) (aggressive or lottery)"
}
