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
bleed-through pages). Middle-click the bar icon to scan straight away.

## Requirements

```
sudo pacman -S sane imagemagick tesseract tesseract-data-eng poppler
sudo pacman -S pdfarranger   # optional, for the Edit button
```

The scanner must show up in `scanimage -L` as a `fujitsu:` device. The ScanSnap S1500
works with SANE's built-in `fujitsu` backend; no firmware or extra driver is needed.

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

Choices made in the panel last until the shell restarts; the settings are the defaults.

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
