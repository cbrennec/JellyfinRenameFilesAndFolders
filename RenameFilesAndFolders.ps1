#Requires -Version 5.1
<#
.SYNOPSIS
    Benennt Jellyfin-Filmdateien und -Ordner anhand der TMDB API um.

.DESCRIPTION
    Das Skript liest alle Filmordner unter einem angegebenen Pfad ein,
    sucht jeden Film über die TMDB API und benennt Ordner, Videodateien,
    Trickplay-Dateien und Preview-Bilder nach dem Schema:
        Filmname (Jahr) [imdbid-ttXXXXXX]

    Im DRY-RUN-Modus (Standard) werden NUR Änderungen protokolliert,
    aber KEINE Dateien angefasst.

.PARAMETER MoviesRoot
    Pfad zum Hauptverzeichnis der Filme, z.B. "Z:\Movies"

.PARAMETER TmdbApiKey
    Dein TMDB API-Key (kostenlos unter https://www.themoviedb.org/settings/api)

.PARAMETER DryRun
    Schalter: Wenn gesetzt (Standard), werden keine Änderungen vorgenommen.
    Zum echten Umbenennen: -DryRun:$false

.PARAMETER LogFile
    Pfad zur Protokolldatei. Standard: Skriptverzeichnis\rename_log_DATUM.txt

.PARAMETER Language
    Bevorzugte Sprache für TMDB-Suche. Standard: "de-DE"

.PARAMETER SkipConfirm
    Schalter: Wenn gesetzt, wird die Bestätigungsfrage beim Filmauswählen übersprungen.
    Der erste Treffer wird automatisch akzeptiert (bei ID-Suche) bzw. die Auswahl
    sofort übernommen ohne nochmaliges [j/n].

.PARAMETER AutoSkipRenamed
    Schalter: Wenn gesetzt, werden Ordner automatisch übersprungen, die bereits dem
    Zielformat "Filmname (Jahr) [imdbid-ttXXXXXX]" entsprechen.

.EXAMPLE
    # Nur Protokoll (kein Umbenennen):
    .\Rename-JellyfinMovies.ps1 -MoviesRoot "Z:\Movies" -TmdbApiKey "deinKey"

.EXAMPLE
    # Echtes Umbenennen ohne Bestätigungsfragen, bereits benannte Ordner überspringen:
    .\Rename-JellyfinMovies.ps1 -MoviesRoot "Z:\Movies" -TmdbApiKey "deinKey" -DryRun:$false -SkipConfirm -AutoSkipRenamed

.EXAMPLE
    # Echtes Umbenennen:
    .\Rename-JellyfinMovies.ps1 -MoviesRoot "Z:\Movies" -TmdbApiKey "deinKey" -DryRun:$false
#>

[CmdletBinding(SupportsShouldProcess)]
param(
    [Parameter(Mandatory = $true)]
    [string]$MoviesRoot,

    [Parameter(Mandatory = $true)]
    [string]$TmdbApiKey,

    [Parameter()]
    [switch]$DryRun = $true,

    [Parameter()]
    [string]$LogFile = "",

    [Parameter()]
    [string]$Language = "de-DE",

    [Parameter()]
    [switch]$SkipConfirm,

    [Parameter()]
    [switch]$AutoSkipRenamed
)

# LogFile-Pfad bestimmen falls nicht angegeben
if (-not $LogFile) {
    $scriptDir = if ($PSScriptRoot) { $PSScriptRoot } `
                 elseif ($MyInvocation.MyCommand.Path) { Split-Path -Parent $MyInvocation.MyCommand.Path } `
                 else { $PWD.Path }
    $LogFile = Join-Path $scriptDir ("rename_log_" + (Get-Date -Format "yyyyMMdd_HHmmss") + ".txt")
}

# -------------------------------------------------------------
# KONFIGURATION
# -------------------------------------------------------------

$TMDB_BASE = "https://api.themoviedb.org/3"

# Dateierweiterungen die als Videodateien gelten
$VideoExtensions = @(".mkv", ".mp4", ".avi", ".m4v", ".ts", ".wmv", ".mov", ".iso", ".m2ts")

# Dateierweiterungen für Preview-Bilder / Artwork
$ImageExtensions = @(".jpg", ".jpeg", ".png", ".webp", ".tbn")

# Trickplay-Verzeichnisname (Jellyfin Standard)
$TrickplayDirName = "trickplay"

# Jellyfin Standard-Artwork-Dateinamen (diese werden NICHT umbenannt)
$KnownArtworkNames = @(
    "poster", "backdrop", "fanart", "landscape",
    "banner", "thumb", "logo", "clearart",
    "discart", "keyart", "folder"
)

# Konsolenfarben
$ColInfo = "Cyan"
$ColOk   = "Green"
$ColWarn = "Yellow"
$ColErr  = "Red"
$ColDry  = "Magenta"

# -------------------------------------------------------------
# LOGGING
# -------------------------------------------------------------

$LogBuffer = [System.Collections.Generic.List[string]]::new()

function Write-Log {
    param(
        [string]$Message,
        [string]$Level = "INFO"
    )
    $timestamp = Get-Date -Format "yyyy-MM-dd HH:mm:ss"
    $line = "[$timestamp] [$Level] $Message"
    $LogBuffer.Add($line)
    switch ($Level) {
        "OK"    { Write-Host $line -ForegroundColor $ColOk }
        "WARN"  { Write-Host $line -ForegroundColor $ColWarn }
        "ERROR" { Write-Host $line -ForegroundColor $ColErr }
        "DRY"   { Write-Host $line -ForegroundColor $ColDry }
        default { Write-Host $line -ForegroundColor $ColInfo }
    }
}

function Save-Log {
    $LogBuffer | Out-File -FilePath $LogFile -Encoding UTF8
    Write-Host "`nProtokoll gespeichert unter: $LogFile" -ForegroundColor $ColOk
}

# -------------------------------------------------------------
# HILFSFUNKTIONEN
# -------------------------------------------------------------

function Sanitize-Filename {
    param([string]$Name)
    $invalid = [IO.Path]::GetInvalidFileNameChars() -join ''
    $re = "[{0}]" -f [regex]::Escape($invalid)
    return ($Name -replace $re, '').Trim()
}

function Build-TargetName {
    param(
        [string]$Title,
        [string]$Year,
        [string]$ImdbId
    )
    $cleanTitle = Sanitize-Filename -Name $Title
    if ($ImdbId) {
        return "$cleanTitle ($Year) [imdbid-$ImdbId]"
    } else {
        return "$cleanTitle ($Year)"
    }
}

function Test-AlreadyRenamed {
    param([string]$FolderName)
    # Prüft ob der Ordnername bereits dem Schema "Titel (Jahr) [imdbid-ttXXXXXX]" entspricht
    return $FolderName -match '^\S.+\(\d{4}\)\s+\[imdbid-tt\d+\]$'
}

# -------------------------------------------------------------
# TMDB API
# -------------------------------------------------------------

function Search-TmdbMovie {
    param(
        [string]$Query,
        [string]$Lang = $Language
    )
    $encoded = [uri]::EscapeDataString($Query)
    $url = "$TMDB_BASE/search/movie?api_key=$TmdbApiKey&query=$encoded&language=$Lang&include_adult=false"
    try {
        $resp = Invoke-RestMethod -Uri $url -Method Get -ErrorAction Stop
        return $resp.results
    } catch {
        Write-Log "TMDB-Suche fehlgeschlagen fuer '$Query': $_" -Level "ERROR"
        return @()
    }
}

function Get-TmdbMovieDetails {
    param([int]$TmdbId)
    $url = "$TMDB_BASE/movie/${TmdbId}?api_key=$TmdbApiKey&append_to_response=external_ids&language=$Language"
    try {
        $resp = Invoke-RestMethod -Uri $url -Method Get -ErrorAction Stop
        return $resp
    } catch {
        Write-Log "TMDB-Details fehlgeschlagen fuer ID ${TmdbId}: $_" -Level "ERROR"
        return $null
    }
}

function Get-TmdbMovieByImdbId {
    param([string]$ImdbId)
    # Sicherstellen dass das "tt"-Präfix vorhanden ist
    if ($ImdbId -notmatch '^tt') { $ImdbId = "tt$ImdbId" }
    $url = "$TMDB_BASE/find/${ImdbId}?api_key=$TmdbApiKey&external_source=imdb_id&language=$Language"
    try {
        $resp = Invoke-RestMethod -Uri $url -Method Get -ErrorAction Stop
        if ($resp.movie_results -and $resp.movie_results.Count -gt 0) {
            return $resp.movie_results[0]
        }
        return $null
    } catch {
        Write-Log "TMDB-Suche per IMDB-ID fehlgeschlagen fuer '${ImdbId}': $_" -Level "ERROR"
        return $null
    }
}

# -------------------------------------------------------------
# INTERAKTIVE FILMSUCHE
# -------------------------------------------------------------

function Find-MovieInteractive {
    param([string]$FolderName)

    Write-Host "`n-------------------------------------------------------" -ForegroundColor $ColWarn
    Write-Host "  Filmordner : $FolderName" -ForegroundColor White
    Write-Host "-------------------------------------------------------" -ForegroundColor $ColWarn

    $searchQuery = $FolderName

    while ($true) {
        Write-Host "`n  Suche nach: '$searchQuery' ..." -ForegroundColor $ColInfo

        $results   = @()
        $directHit = $null   # Bei ID-Suche direkt ein Detail-Objekt

        # ---- Eingabe auswerten: TMDB-ID, IMDB-ID oder Textsuche ----
        if ($searchQuery -match '^\d+$') {
            # Reine Zahl -> TMDB-ID
            Write-Host "  (Erkannt als TMDB-ID)" -ForegroundColor $ColInfo
            $directHit = Get-TmdbMovieDetails -TmdbId ([int]$searchQuery)
            if (-not $directHit) {
                Write-Host "  Kein Film mit TMDB-ID '$searchQuery' gefunden." -ForegroundColor $ColErr
            }
        } elseif ($searchQuery -match '^tt\d+$' -or $searchQuery -match '^\d{7,8}$') {
            # "ttXXXXXXX" oder reine 7-8-stellige Zahl -> IMDB-ID
            $imdbLookup = $searchQuery
            if ($imdbLookup -notmatch '^tt') { $imdbLookup = "tt$imdbLookup" }
            Write-Host "  (Erkannt als IMDB-ID: $imdbLookup)" -ForegroundColor $ColInfo
            $found = Get-TmdbMovieByImdbId -ImdbId $imdbLookup
            if ($found) {
                $directHit = Get-TmdbMovieDetails -TmdbId $found.id
            }
            if (-not $directHit) {
                Write-Host "  Kein Film mit IMDB-ID '$imdbLookup' gefunden." -ForegroundColor $ColErr
            }
        } else {
            # Normaler Suchbegriff
            $results   = @(Search-TmdbMovie -Query $searchQuery -Lang "de-DE")
            $resultsEn = @(Search-TmdbMovie -Query $searchQuery -Lang "en-US")
            $existingIds = $results | ForEach-Object { $_.id }
            foreach ($r in $resultsEn) {
                if ($r.id -notin $existingIds) { $results += $r }
            }
        }

        # ---- Direkt-Treffer (ID-Suche) anzeigen und ggf. bestätigen ----
        if ($directHit) {
            $imdbId = $directHit.external_ids.imdb_id
            $year   = if ($directHit.release_date -and $directHit.release_date.Length -ge 4) {
                $directHit.release_date.Substring(0, 4)
            } else { "????" }
            $title  = $directHit.title

            $targetName = Build-TargetName -Title $title -Year $year -ImdbId $imdbId

            Write-Host "`n  Gefunden:" -ForegroundColor $ColOk
            Write-Host ("    Titel  : {0}" -f $title)      -ForegroundColor White
            Write-Host ("    Jahr   : {0}" -f $year)        -ForegroundColor White
            Write-Host ("    IMDB   : {0}" -f $(if ($imdbId) { $imdbId } else { "nicht verfuegbar" })) -ForegroundColor White
            Write-Host ("    Ziel   : {0}" -f $targetName)  -ForegroundColor $ColOk

            if ($SkipConfirm) {
                Write-Log "  Auto-Bestaetigt (SkipConfirm): $targetName" -Level "INFO"
                return @{ Title = $title; Year = $year; ImdbId = $imdbId }
            }

            $confirm = Read-Host "`n  Bestaetigen? [j/n]"
            if ($confirm -eq 'j') {
                return @{ Title = $title; Year = $year; ImdbId = $imdbId }
            }
            # Bei 'n' weiter in der Schleife (neuer Suchbegriff möglich)
            $searchQuery = Read-Host "  Neuer Suchbegriff / TMDB-ID / IMDB-ID"
            continue
        }

        # ---- Trefferliste (Textsuche) anzeigen ----
        if ($results.Count -eq 0) {
            Write-Host "  Keine Ergebnisse gefunden." -ForegroundColor $ColErr
        } else {
            Write-Host "`n  Gefundene Filme:" -ForegroundColor $ColInfo
            $index = 1
            foreach ($movie in ($results | Select-Object -First 8)) {
                $year = if ($movie.release_date -and $movie.release_date.Length -ge 4) {
                    $movie.release_date.Substring(0, 4)
                } else { "????" }
                $origInfo = if ($movie.original_title -ne $movie.title) {
                    " / $($movie.original_title)"
                } else { "" }
                Write-Host ("  [{0}] {1} ({2}){3}   [TMDB-ID: {4}]" -f `
                    $index, $movie.title, $year, $origInfo, $movie.id) -ForegroundColor White
                $index++
            }
        }

        Write-Host ""
        Write-Host "  [1-8]  Film auswaehlen" -ForegroundColor $ColInfo
        Write-Host "  [s]    Neuen Suchbegriff / TMDB-ID / IMDB-ID eingeben" -ForegroundColor $ColInfo
        Write-Host "  [x]    Diesen Film ueberspringen" -ForegroundColor $ColWarn
        Write-Host ""

        $userInput = Read-Host "  Auswahl"

        if ($userInput -eq 'x') {
            Write-Log "Film uebersprungen (manuell): $FolderName" -Level "WARN"
            return $null
        }

        if ($userInput -eq 's') {
            $searchQuery = Read-Host "  Neuer Suchbegriff / TMDB-ID / IMDB-ID"
            continue
        }

        $choice = 0
        if ([int]::TryParse($userInput, [ref]$choice) -and
            $choice -ge 1 -and
            $choice -le [Math]::Min(8, $results.Count)) {

            $selected = $results[$choice - 1]
            $details  = Get-TmdbMovieDetails -TmdbId $selected.id

            if (-not $details) {
                Write-Host "  Konnte Details nicht laden, bitte erneut versuchen." -ForegroundColor $ColErr
                continue
            }

            $imdbId = $details.external_ids.imdb_id
            $year   = if ($details.release_date -and $details.release_date.Length -ge 4) {
                $details.release_date.Substring(0, 4)
            } else { "????" }
            $title  = $details.title

            $targetName = Build-TargetName -Title $title -Year $year -ImdbId $imdbId

            Write-Host "`n  Ausgewaehlt:" -ForegroundColor $ColOk
            Write-Host ("    Titel  : {0}" -f $title)  -ForegroundColor White
            Write-Host ("    Jahr   : {0}" -f $year)   -ForegroundColor White
            Write-Host ("    IMDB   : {0}" -f $(if ($imdbId) { $imdbId } else { "nicht verfuegbar" })) -ForegroundColor White
            Write-Host ("    Ziel   : {0}" -f $targetName) -ForegroundColor $ColOk

            if ($SkipConfirm) {
                Write-Log "  Auto-Bestaetigt (SkipConfirm): $targetName" -Level "INFO"
                return @{ Title = $title; Year = $year; ImdbId = $imdbId }
            }

            $confirm = Read-Host "`n  Bestaetigen? [j/n]"
            if ($confirm -eq 'j') {
                return @{ Title = $title; Year = $year; ImdbId = $imdbId }
            }
        } else {
            Write-Host "  Ungueltige Eingabe, bitte erneut versuchen." -ForegroundColor $ColErr
        }
    }
}

# -------------------------------------------------------------
# DATEIEN UMBENENNEN
# -------------------------------------------------------------

function Rename-SafeItem {
    param(
        [string]$OldPath,
        [string]$NewPath
    )
    if ($OldPath -eq $NewPath) {
        Write-Log "  Bereits korrekt benannt: $(Split-Path $OldPath -Leaf)" -Level "INFO"
        return $true
    }
    if ($DryRun) {
        Write-Log "  [DRY] '$OldPath'  -->  '$(Split-Path $NewPath -Leaf)'" -Level "DRY"
        return $true
    }
    if (Test-Path $NewPath) {
        Write-Log "  Ziel existiert bereits, ueberspringe: '$NewPath'" -Level "WARN"
        return $false
    }
    try {
        Rename-Item -Path $OldPath -NewName (Split-Path $NewPath -Leaf) -ErrorAction Stop
        Write-Log "  OK: '$(Split-Path $OldPath -Leaf)'  -->  '$(Split-Path $NewPath -Leaf)'" -Level "OK"
        return $true
    } catch {
        Write-Log "  FEHLER beim Umbenennen '$OldPath': $_" -Level "ERROR"
        return $false
    }
}

function Process-MovieFolder {
    param(
        [System.IO.DirectoryInfo]$Folder,
        [hashtable]$MovieInfo
    )

    $targetName    = Build-TargetName -Title $MovieInfo.Title -Year $MovieInfo.Year -ImdbId $MovieInfo.ImdbId
    $parentPath    = $Folder.Parent.FullName
    $newFolderPath = Join-Path $parentPath $targetName

    Write-Log "Verarbeite: '$($Folder.Name)'  -->  '$targetName'" -Level "INFO"

    # -- 1) Videodateien --------------------------------------
    $videoFiles = Get-ChildItem -Path $Folder.FullName -File |
                  Where-Object { $VideoExtensions -contains $_.Extension.ToLower() }

    foreach ($vf in $videoFiles) {
        $newName = $targetName + $vf.Extension
        $newPath = Join-Path $Folder.FullName $newName
        Rename-SafeItem -OldPath $vf.FullName -NewPath $newPath | Out-Null
    }

    # -- 2) Artwork / Vorschaubilder --------------------------
    # Nur Dateien umbenennen, deren Basis-Name NICHT einem bekannten
    # Jellyfin-Artwork-Namen entspricht (poster, backdrop usw.)
    $imageFiles = Get-ChildItem -Path $Folder.FullName -File |
                  Where-Object { $ImageExtensions -contains $_.Extension.ToLower() }

    foreach ($img in $imageFiles) {
        $baseName = [IO.Path]::GetFileNameWithoutExtension($img.Name).ToLower()
        if ($baseName -notin $KnownArtworkNames) {
            $newName = $targetName + $img.Extension
            $newPath = Join-Path $Folder.FullName $newName
            Rename-SafeItem -OldPath $img.FullName -NewPath $newPath | Out-Null
        }
    }

    # -- 3) Trickplay-Unterordner + *.trickplay -----------------

    # 3a) Klassischer Jellyfin trickplay-Ordner
    $trickplayRoot = Join-Path $Folder.FullName $TrickplayDirName
    if (Test-Path $trickplayRoot) {
        $trickplaySubDirs = Get-ChildItem -Path $trickplayRoot -Directory
        foreach ($tpDir in $trickplaySubDirs) {

            $expectedName = $targetName
            if ($tpDir.Name -eq $expectedName) {
                Write-Log "  Trickplay bereits korrekt: $($tpDir.Name)" -Level "INFO"
                continue
            }

            $newTpPath = Join-Path $trickplayRoot $expectedName
            Rename-SafeItem -OldPath $tpDir.FullName -NewPath $newTpPath | Out-Null
        }
        Write-Log "  Trickplay-Unterordner verarbeitet." -Level "INFO"
    }

    # 3b) Ordner mit Endung ".trickplay" im Filmordner
    $trickplayLikeDirs = Get-ChildItem -Path $Folder.FullName -Directory |
                         Where-Object { $_.Name -like "*.trickplay" }

    foreach ($tpDir in $trickplayLikeDirs) {

        $expectedName = "$targetName.trickplay"

        if ($tpDir.Name -eq $expectedName) {
            Write-Log "  .trickplay-Ordner bereits korrekt: $($tpDir.Name)" -Level "INFO"
            continue
        }

        $newTpPath = Join-Path $Folder.FullName $expectedName
        Rename-SafeItem -OldPath $tpDir.FullName -NewPath $newTpPath | Out-Null
    }

    # -- 4) Filmordner selbst (immer als Letztes!) ------------
    Rename-SafeItem -OldPath $Folder.FullName -NewPath $newFolderPath | Out-Null
}

# -------------------------------------------------------------
# HAUPTPROGRAMM
# -------------------------------------------------------------

Clear-Host
Write-Host "===========================================================" -ForegroundColor $ColInfo
Write-Host "   Jellyfin Movie Renamer  -  powered by TMDB API" -ForegroundColor White
Write-Host "===========================================================" -ForegroundColor $ColInfo
if ($DryRun) {
    Write-Host "   MODUS : DRY-RUN  (keine Dateien werden veraendert!)" -ForegroundColor $ColDry
} else {
    Write-Host "   MODUS : LIVE  (Dateien werden WIRKLICH umbenannt!)" -ForegroundColor $ColErr
}
Write-Host "   Pfad  : $MoviesRoot"
Write-Host "   Log   : $LogFile"
Write-Host ("   Bestätigung überspringen : {0}" -f $(if ($SkipConfirm)     { "JA" } else { "nein" }))
Write-Host ("   Bereits benannte überspr.: {0}" -f $(if ($AutoSkipRenamed) { "JA" } else { "nein" }))
Write-Host "===========================================================`n" -ForegroundColor $ColInfo

# Pfad prüfen
if (-not (Test-Path $MoviesRoot)) {
    Write-Log "Verzeichnis nicht gefunden: $MoviesRoot" -Level "ERROR"
    exit 1
}

# Alle direkten Unterordner einlesen (je ein Film)
$movieFolders = Get-ChildItem -Path $MoviesRoot -Directory | Sort-Object Name
Write-Log "Gefundene Filmordner: $($movieFolders.Count)" -Level "INFO"

$stats = @{ Total = 0; Renamed = 0; Skipped = 0; Errors = 0 }

foreach ($folder in $movieFolders) {
    $stats.Total++

    # AutoSkipRenamed: Ordner überspringen die bereits korrekt benannt sind
    if ($AutoSkipRenamed -and (Test-AlreadyRenamed -FolderName $folder.Name)) {
        Write-Log "Bereits korrekt benannt, uebersprungen: '$($folder.Name)'" -Level "OK"
        $stats.Skipped++
        continue
    }

    $movieInfo = Find-MovieInteractive -FolderName $folder.Name

    if ($null -eq $movieInfo) {
        $stats.Skipped++
        continue
    }

    try {
        Process-MovieFolder -Folder $folder -MovieInfo $movieInfo
        $stats.Renamed++
    } catch {
        Write-Log "Unerwarteter Fehler bei '$($folder.Name)': $_" -Level "ERROR"
        $stats.Errors++
    }
}

# Zusammenfassung
Write-Host "`n===========================================================" -ForegroundColor $ColInfo
Write-Host "   ZUSAMMENFASSUNG" -ForegroundColor White
Write-Host "===========================================================" -ForegroundColor $ColInfo
Write-Log "Gesamt     : $($stats.Total)"   -Level "INFO"
Write-Log "Verarbeitet: $($stats.Renamed)" -Level "OK"
Write-Log "Uebersprungen: $($stats.Skipped)" -Level "WARN"
Write-Log "Fehler     : $($stats.Errors)"  -Level $(if ($stats.Errors -gt 0) { "ERROR" } else { "OK" })

if ($DryRun) {
    Write-Host "`n  DRY-RUN abgeschlossen - keine Dateien wurden veraendert." -ForegroundColor $ColDry
    Write-Host "  Echtes Umbenennen: Parameter  -DryRun:`$false  hinzufuegen.`n" -ForegroundColor $ColDry
}

Save-Log
