# ScanSnap for Omarchy

One-button document scanning from the Omarchy bar for Fujitsu ScanSnap and fi-series
scanners, with the clean-up ScanSnap Manager does on Windows:

- duplex scanning, with blank backs removed
- deskew, crop to the paper, despeckle
- automatic colour: pages without colour are stored as grey
- auto-rotation of pages fed upside down or sideways
- one searchable PDF per batch (OCR with tesseract), named like ScanSnap Manager
  (`YYYY_MM_DD_HH_MM_SS.pdf`)

The panel has a **Scan** button with sides, colour and quality choices, and your most
recent scans with thumbnails: click one to open it, or edit its pages in
[PDF Arranger](https://github.com/pdfarranger/pdfarranger) (handy for deleting
bleed-through pages). The trash button moves a scan to the desktop Trash, after a
confirmation. Middle-click the bar icon to scan straight away.

## Requirements

```
sudo pacman -S sane imagemagick tesseract tesseract-data-eng poppler
sudo pacman -S pdfarranger   # optional, for the Edit button
```

The scanner must show up in `scanimage -L` as a `fujitsu:` device. The ScanSnap S1500
works with SANE's built-in `fujitsu` backend; no firmware or extra driver is needed.

## Install

```bash
omarchy plugin add https://github.com/tawman/omarchy-scansnap.git --enable
```

## Remove

```bash
omarchy plugin remove io.github.tawman.scansnap
```

Removing the plugin leaves your scans and the thumbnail cache (`~/.cache/scansnap`) in place.

## Settings

| Setting | Default |
|---|---|
| Save scans to | `~/Documents/ScanSnap` |
| Default sides | Both sides |
| Default colour | Auto |
| Default quality | 300 dpi |
| After a scan | Open in viewer (or PDF Arranger, or nothing) |
| OCR language | `eng` (any tesseract code, e.g. `eng+deu`) |
| Recent scans to show | 6 |

Sides, colour and quality chosen in the panel last until the shell restarts; the settings
are the defaults. The panel's THEN choice (view, arrange or nothing) is saved.

If the scans folder is on a separate drive whose top folder belongs to root, the
desktop can't create that drive's Trash folder and the trash button reports an error.
Create it once:

```
sudo install -d -m 700 -o $USER -g $USER /mnt/yourdrive/.Trash-$(id -u)
```

## Changing settings

Omarchy keeps these settings in `~/.config/omarchy/shell.json`. The panel sets
"After a scan" itself; change the others from a terminal:

```
omarchy bar set io.github.tawman.scansnap outputDir ~/Scans
omarchy bar set io.github.tawman.scansnap ocrLanguage eng+deu
```

## Privacy and limits

- New scans are saved readable by you only (`600`), and a scans folder the plugin
  creates is private (`700`). Page images while scanning and the thumbnail cache live
  in `~/.cache/scansnap`, also private. Those cache folders must be real folders owned by
  you; a symbolic link or someone else's folder there is refused. Files already in your
  scans folder are left as they are.
- Every helper (scanner, ImageMagick, tesseract, poppler) runs with a time limit, and
  **Cancel** stops them all, not just the script; if anything is still running ten
  seconds later it is killed.
- One scan is limited to 300 pages, 20 minutes in the feeder, 2 minutes of clean-up per
  page, OCR time in proportion to the pages, one hour overall, and 8 GB of temporary
  space (less if the disk is fuller). The space limit holds for the whole job, clean-up and
  OCR included. Raw page images are deleted as each page is done.
- The recent-scans list gives each PDF 10 seconds for its page count and thumbnail,
  30 seconds for the whole list (from the start), and skips both for PDFs over 200 MB.

To change a limit, set the variable in the shell's environment: `SCANSNAP_MAX_PAGES`,
`SCANSNAP_SCAN_SECONDS`, `SCANSNAP_PAGE_SECONDS`, `SCANSNAP_OCR_PAGE_SECONDS`,
`SCANSNAP_TOTAL_SECONDS`, `SCANSNAP_TMP_MB`, `SCANSNAP_PROBE_SECONDS`,
`SCANSNAP_LIST_SECONDS`, `SCANSNAP_THUMB_MAX_MB`.

## Command line

The plugin's engine is the bundled `scansnap` script, which also works on its own, for
example from a keybinding:

```
scansnap -O                 # scan the feeder, open the PDF
scansnap -s -g -n receipt   # front only, greyscale, named receipt.pdf
scansnap -h                 # all options
```

## License

MIT
