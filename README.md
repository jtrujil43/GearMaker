# GearMaker

GearMaker is a standalone Perl script that reads a simple spur gear specification file and writes an ASCII STL file that can be opened in common slicers for 3D printing.

## Requirements

- Perl 5
- No non-core Perl modules are required

## Usage

```bash
perl /home/runner/work/GearMaker/GearMaker/gearmaker.pl gear.spec
perl /home/runner/work/GearMaker/GearMaker/gearmaker.pl --output gear.stl gear.spec
```

If no output path is provided, the script writes the STL next to the specification file with the same base name and a `.stl` extension.

## Gear specification format

The specification file uses `key = value` or `key: value` pairs. Blank lines and lines beginning with `#` or `;` are ignored.

### Required keys

- `teeth` - integer tooth count
- `module` - metric gear module in millimeters
- `thickness` - gear thickness in millimeters

### Optional keys

- `name` - STL solid name
- `pressure_angle` - tooth pressure angle in degrees, default `20`
- `addendum` - tooth addendum in millimeters, default `module`
- `clearance` - extra root clearance in millimeters, default `0.25 * module`
- `dedendum` - tooth dedendum in millimeters, default `addendum + clearance`
- `backlash` - backlash at the pitch circle in millimeters, default `0`
- `involute_steps` - number of points used to sample each involute flank, default `12`
- `arc_steps` - number of segments used for tooth tip and root arcs, default `6`

## Example specification

```ini
name = demo_gear
teeth = 24
module = 2
thickness = 8
pressure_angle = 20
backlash = 0.1
involute_steps = 16
arc_steps = 8
```

Generate the STL:

```bash
perl /home/runner/work/GearMaker/GearMaker/gearmaker.pl --output demo_gear.stl demo_gear.spec
```

## Notes

- The script generates a solid spur gear body without a center bore or hub features.
- Output is an ASCII STL mesh built directly by the Perl script.
