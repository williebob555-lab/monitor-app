# Panel art examples

Worked examples of the pixel-art faceplate pipeline (lite/FORMAT.md
"Panel art"). Each folder holds the source image (`front.*`, CC0 1.0 where present, from
the NetBox device-type library's elevation images), the hand-written
`spec.json`, and the output: `panel.png` (1 px per mm), `preview.png` (4x)
and `panel.json`.

Re-render one (from `lite/core`):

    dart run bin/panelart.dart ../panels/cisco-c9200-24p/spec.json ../panels/cisco-c9200-24p

| Folder | What it shows |
|---|---|
| `apc-smt1500rmi2uc` | 2U UPS on a dark chassis: grille, logo, LCD with text, four status LEDs bound to UPS readings, five buttons, all declared |
| `cisco-c9200-24p` | 24 RJ45 ports found automatically (numbered and latch-flipped like the real switch); USB, vents and labels declared |
| `mikrotik-crs326-24g-2s-plus-rm` | Almost fully automatic: 25 RJ45, 2 SFP+ and the lit LEDs found; three labels declared |
| `dell-poweredge-r640` | 1U server: ten drive bays from one repeated line, VGA, USB, power button |
