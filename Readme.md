# JellyfinRenameFilesAndFolders

A PowerShell script that renames your Jellyfin movie folders and files using the [TMDB API](https://www.themoviedb.org/), bringing everything into a clean, consistent naming scheme that Jellyfin loves.

**Target format:**
```
Movie Title (Year) [imdbid-ttXXXXXX]
```

---

## Features

- 🔍 **Interactive search** — search by title, TMDB ID, or IMDB ID
- 🎬 **Renames folders, video files, artwork, and Trickplay directories** in one pass
- 🌐 **Bilingual search** — queries TMDB in German and English, merges results
- 🔎 **IMDB ID shown in search results** — no need to look them up separately
- 🧪 **Dry-run mode by default** — shows what *would* happen without touching any files
- ⏩ **`-SkipConfirm`** — skip the confirmation prompt for faster batch processing
- ⏭️ **`-AutoSkipRenamed`** — automatically skip folders already matching the target format
- 📝 **Full logging** — every action is written to a timestamped log file

---

## Requirements

- PowerShell 5.1 or newer (Windows PowerShell or PowerShell 7+)
- A free [TMDB API key](https://www.themoviedb.org/settings/api)

---

## Installation

1. Clone or download this repository
2. Place `Rename-JellyfinMovies.ps1` anywhere on your system
3. Get a free TMDB API key at [themoviedb.org](https://www.themoviedb.org/settings/api)

---

## Usage

### Dry-run (default — no files are changed)
```powershell
.\Rename-JellyfinMovies.ps1 -MoviesRoot "Z:\Movies" -TmdbApiKey "yourApiKey"
```

### Live rename
```powershell
.\Rename-JellyfinMovies.ps1 -MoviesRoot "Z:\Movies" -TmdbApiKey "yourApiKey" -DryRun:$false
```

### Skip confirmation prompts
```powershell
.\Rename-JellyfinMovies.ps1 -MoviesRoot "Z:\Movies" -TmdbApiKey "yourApiKey" -DryRun:$false -SkipConfirm
```

### Skip already correctly named folders + no confirmation
```powershell
.\Rename-JellyfinMovies.ps1 -MoviesRoot "Z:\Movies" -TmdbApiKey "yourApiKey" -DryRun:$false -SkipConfirm -AutoSkipRenamed
```

---

## Parameters

| Parameter | Type | Default | Description |
|---|---|---|---|
| `-MoviesRoot` | String | *(required)* | Path to your movies root directory |
| `-TmdbApiKey` | String | *(required)* | Your TMDB API key |
| `-DryRun` | Switch | `$true` | If set, no files are renamed. Disable with `-DryRun:$false` |
| `-LogFile` | String | auto | Path to the log file. Defaults to `rename_log_YYYYMMDD_HHmmss.txt` in the script directory |
| `-Language` | String | `de-DE` | Preferred language for TMDB search results |
| `-SkipConfirm` | Switch | `$false` | Skip the `[j/n]` confirmation after selecting a movie |
| `-AutoSkipRenamed` | Switch | `$false` | Automatically skip folders already matching the target format |

---

## Interactive Search

For each movie folder the script will prompt you to find the correct match. You can search in three ways:

| Input | Behaviour |
|---|---|
| Any text | Full-text search on TMDB (German + English) |
| A number, e.g. `27205` | Direct lookup by TMDB ID |
| `tt` prefix or 7–8 digits, e.g. `tt1375666` | Direct lookup by IMDB ID |

Search results show both TMDB and IMDB IDs:
```
  [1] Inception (2010)   [TMDB: 27205] [IMDB: tt1375666]
  [2] ...
```

During a session you can also:
- Enter `s` to search again with a different query
- Enter `x` to skip the current folder

---

## What Gets Renamed

For each movie folder the script renames:

1. **The folder itself** — `Inception (2010) [imdbid-tt1375666]`
2. **Video files** — `.mkv`, `.mp4`, `.avi`, `.m4v`, `.ts`, `.wmv`, `.mov`, `.iso`, `.m2ts`
3. **Artwork/preview images** — `.jpg`, `.jpeg`, `.png`, `.webp`, `.tbn` *(standard Jellyfin artwork names like `poster`, `backdrop`, `fanart` etc. are left untouched)*
4. **Trickplay directories** — both the classic `trickplay/<n>/` subfolder and `.trickplay` folders

---

## Logging

Every run produces a log file in the script directory:
```
rename_log_20250101_143000.txt
```

The log contains all actions taken (or simulated in dry-run), including skipped and failed items.

---
## ToDos
* different files for different film versions (e.g. Directors Cut) are not recognized
* split movies like Ben Hur that com in multiple parts are not recognized
* language is so far german only
---

## License

MIT License

Copyright (c) 2025 [cbrennec](https://github.com/cbrennec)

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.