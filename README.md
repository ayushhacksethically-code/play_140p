# play_140p

Personal terminal media player & utility hub. Minimal-bandwidth video 
playback with digital wellbeing, using mpv + yt-dlp.

## ⚠️ Disclaimer

**Personal utility** — tested on my own's setup (Fedora 44, x86_64). 
Not production-ready. Not tested across all Linux distributions.

## Requirements

- `mpv` — video player
- `yt-dlp` — YouTube extractor  
- `fzf` — interactive menus
- `ffmpeg` — audio extraction
- `node` — JS runtime for yt-dlp challenges
- `curl` — downloads
- Optional: `chafa` or ImageMagick `convert` for thumbnail previews
- Optional: `bgutil-pot` PO token generator (auto-downloaded on first run)

## Build & Install

    nim c -d:release play_140p.nim
    cp play_140p ~/.local/bin/

Or run `play_140p setup` after first build to install missing deps.

## Usage

    play_140p                        # Auto-play from clipboard or menu
    play_140p <url>                  # Stream URL at 144p + 1.5x
    play_140p "search query"         # YouTube search
    play_140p <url> 240p 1.5x        # Custom resolution + speed
    play_140p anime "Naruto"         # Anime via ani-cli backend
    play_140p transcribe audio.mp3   # Speech to text
    play_140p --doctor               # Health check
    play_140p --help                 # Full help

## Digital Wellbeing

60-minute session limit with 4-hour cooldown.

## Configuration

`~/.config/play_140p/config.json`

Environment overrides:
- `PLAY_140P_COOKIES` — "auto" | "none" | browser name
- `PLAY_140P_SPEED` — playback speed  
- `PLAY_140P_WHISPER` — whisper model ("tiny" | "base" | "small")
- `PLAY_140P_DEBUG` — enable debug logging

## Logs

`~/.cache/play_140p/logs/`
