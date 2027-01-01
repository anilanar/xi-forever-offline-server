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
# The overlay files of the modules that modules\init.txt lists (modules\<module>\data\zones\<zone>\mobs.yaml) get the
# same treatment: the server merges them over the main file, and a "slots:" list in one replaces the main list whole
# (mergeYaml in src\map\data\yaml\merge.cpp), so the Phoenix module's copy brought the pairs back (2026-12-31).
#
# A launcher server update overwrites data\zones and the modules, so run this again after every update (see ANIL-CHANGES.md).
# The zone list below is the one source of truth; -All does every zone.
#   powershell -ExecutionPolicy Bypass -File unslot.ps1            (the zones in $Zones)
#   powershell -ExecutionPolicy Bypass -File unslot.ps1 -All
# Takes effect at the next server start. Running it twice changes nothing. The update's original of each file is kept in
# C:\XIForeverOffline\backups\unslot\<server commit>\<zone>\mobs.yaml (saved on the first run after an update),
# an overlay's in ...\<server commit>\modules\<module>\data\zones\<zone>\mobs.yaml. Tests: test_unslot.py (they pass -Kit).
[CmdletBinding()]
param([switch]$All, [string]$Kit = 'C:\XIForeverOffline')

$Zones = @('valkurm_dunes')

$Server = Join-Path $Kit 'server'
$ZoneDir = Join-Path $Server 'data\zones'
$version = (Select-String -Path (Join-Path $Server 'VERSION.txt') -Pattern '^commit\s+(\w{10})' |
    Select-Object -First 1).Matches[0].Groups[1].Value
$Backup = Join-Path $Kit "backups\unslot\$version"

$targets = if ($All) { Get-ChildItem $ZoneDir -Directory | ForEach-Object Name } else { $Zones }
$utf8 = New-Object System.Text.UTF8Encoding($false)

# the data folders modules\init.txt loads, in its order (getDataModulePaths in src\map\data\yaml\merge.cpp)
$Modules = @()
$init = Join-Path $Server 'modules\init.txt'
if (Test-Path $init) {
    foreach ($line in [IO.File]::ReadAllLines($init)) {
        $line = $line.Trim()
        if (-not $line -or $line.StartsWith('#')) { continue }
        $parts = @($line -split '[\\/]' | Where-Object { $_ })
        $folder = if ($parts -ccontains 'data') { $parts -join '\' } else { $parts[0] + '\data' }
        if ($Modules -notcontains $folder) { $Modules += $folder }
    }
}

foreach ($zone in $targets) {
    # the main file, then the overlays
    $files = @(@{ Label = $zone; File = (Join-Path $ZoneDir "$zone\mobs.yaml"); Orig = (Join-Path $Backup "$zone\mobs.yaml"); Overlay = $false })
    if (-not (Test-Path $files[0].File)) { Write-Output "$zone : no mobs.yaml"; continue }
    foreach ($folder in $Modules) {
        $rel = "modules\$folder\zones\$zone\mobs.yaml"
        if (Test-Path (Join-Path $Server $rel)) {
            $files += @{ Label = "$zone, overlay $($folder.Replace('\', '/'))"; File = (Join-Path $Server $rel); Orig = (Join-Path $Backup $rel); Overlay = $true }
        }
    }

    # which mobs are aggressive, over all files: templates with "aggressive: true", and spawn entries (by id) with it or
    # with such a template. A later file's template wins, "aggressive: true" in any of them counts.
    $aggroTemplate = @{}; $template = @{}; $aggroId = @{}
    foreach ($f in $files) {
        $f.Text = if (Test-Path $f.Orig) { [IO.File]::ReadAllText($f.Orig) } else { [IO.File]::ReadAllText($f.File) }
        $f.Lines = $f.Text -split "\r?\n"
        $section = ''; $name = $null
        foreach ($l in $f.Lines) {
            if ($l -match '^(\w+):') { $section = $Matches[1]; $name = $null; continue }
            if ($l -match '^  ([A-Za-z0-9_\-]+):\s*(#.*)?$') { $name = $Matches[1]; continue }
            if (-not $name) { continue }
            if ($section -eq 'templates' -and $l -match '^\s+aggressive:\s*true') { $aggroTemplate[$name] = $true }
            if ($section -eq 'spawns') {
                if ($l -match '^\s+template:\s*(\S+)') { $template[$name] = $Matches[1] }
                if ($l -match '^\s+aggressive:\s*true') { $aggroId[$name] = $true }
            }
        }
    }
    $isAggro = {
        param($id)
        if ($aggroId[$id]) { return $true }
        $t = $template[$id]
        return (-not $t) -or [bool]$aggroTemplate[$t]
    }

    foreach ($f in $files) {
        $text = $f.Text; $lines = $f.Lines; $orig = $f.Orig
        $nl = if ($text.Contains("`r`n")) { "`r`n" } else { "`n" }

        $start = [Array]::IndexOf($lines, 'slots:')
        if ($start -lt 0) {
            if (-not $f.Overlay) { Write-Output "$($f.Label) : no slots" }
            continue
        }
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
            New-Item -ItemType Directory -Force (Split-Path $orig) | Out-Null
            Copy-Item $f.File $orig
        }

        $out = New-Object System.Collections.Generic.List[string]
        if ($start -gt 0) { $out.AddRange([string[]]$lines[0..($start - 1)]) }
        if ($keep.Count -gt 0) {
            $out.Add('slots:')
            foreach ($b in $keep) { $out.AddRange([string[]]$b) }
        }
        elseif ($f.Overlay) { $out.Add('slots: []') }   # without the key the main file's list would load
        if ($end -lt $lines.Length) { $out.AddRange([string[]]$lines[$end..($lines.Length - 1)]) }
        # keep the file's final newline as it was
        while ($out.Count -gt 0 -and $out[$out.Count - 1] -eq '') { $out.RemoveAt($out.Count - 1) }
        if ($text.EndsWith("`n")) { $out.Add('') }
        [IO.File]::WriteAllText($f.File, ($out -join $nl), $utf8)
        $summary = ($removedNames | Group-Object | ForEach-Object { "$($_.Count)x $($_.Name)" }) -join ', '
        Write-Output "$($f.Label) : freed $removed shared spawns ($summary), kept $($keep.Count) (aggressive or lottery)"
    }
}
