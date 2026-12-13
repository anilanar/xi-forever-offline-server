# Undo LandSandBoat's shared spawn slots (Jan 2026) for chosen zones, so every regular mob has its own spawn again
# (as before the change, and as HorizonXI plays). Written for Anil, 2026-12-13.
#
# A slot is a "- members:" block in data\zones\<zone>\mobs.yaml; only one mob of a block can be up at a time.
# Plain slots are removed. Slots where any member has a chance or cooldown are KEPT: those are lottery NMs sharing a
# spawn with their placeholders (Valkurm Emperor / Damselfly, Golden Bat / Giant Bat, ...), and removing them would
# let the NM spawn like a normal mob.
#
# A launcher server update overwrites data\zones, so run this again after every update (see ANIL-CHANGES.md).
# The zone list below is the one source of truth; -All does every zone.
#   powershell -ExecutionPolicy Bypass -File unslot.ps1            (the zones in $Zones)
#   powershell -ExecutionPolicy Bypass -File unslot.ps1 -All
# Takes effect at the next server start. Running it twice changes nothing. The original of each file is kept in
# C:\XIForeverOffline\backups\unslot\<zone>\mobs.yaml (the first time only, per server version).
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
    $text = [IO.File]::ReadAllText($file)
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

    $keep = @($blocks | Where-Object { ($_ -join "`n") -match '\b(chance|cooldown)\s*:' })
    $removed = $blocks.Count - $keep.Count
    if ($removed -eq 0) { Write-Output "$zone : nothing to remove ($($keep.Count) lottery slots kept)"; continue }

    $zb = Join-Path $Backup $zone
    if (-not (Test-Path (Join-Path $zb 'mobs.yaml'))) {
        New-Item -ItemType Directory -Force $zb | Out-Null
        Copy-Item $file (Join-Path $zb 'mobs.yaml')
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
    Write-Output "$zone : removed $removed shared spawns, kept $($keep.Count) lottery slots"
}
