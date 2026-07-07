#!/usr/bin/env perl
use strict;
use warnings;
use Getopt::Long qw(GetOptions);
use File::Basename qw(fileparse);

use constant PI => 4 * atan2(1, 1);

my %options;
GetOptions(
    \%options,
    'output=s',
    'help',
) or usage(1);

usage(0) if $options{help};

my $spec_path = shift @ARGV or usage(1);
my $output_path = $options{output} // shift @ARGV // default_output_path($spec_path);

my $spec = read_spec($spec_path);
my $mesh = build_gear_mesh($spec);
write_ascii_stl($output_path, $mesh->{name}, $mesh->{triangles});
print "Wrote $output_path\n";

sub usage {
    my ($exit_code) = @_;
    print <<'USAGE';
Usage: perl gearmaker.pl [--output output.stl] gear.spec
       perl gearmaker.pl gear.spec output.stl

Supported specification keys:
  name, teeth, module, thickness, pressure_angle,
  addendum, dedendum, clearance, backlash,
  involute_steps, arc_steps
USAGE
    exit $exit_code;
}

sub default_output_path {
    my ($spec_path) = @_;
    my ($name, $dir) = fileparse($spec_path, qr/\.[^.]*/);
    return $dir . $name . '.stl';
}

sub read_spec {
    my ($path) = @_;
    open my $fh, '<', $path or die "Unable to read $path: $!\n";

    my %raw;
    my %allowed = map { $_ => 1 } qw(
      name teeth module thickness pressure_angle
      addendum dedendum clearance backlash
      involute_steps arc_steps
    );

    my $line_number = 0;
    while (my $line = <$fh>) {
        ++$line_number;
        chomp $line;
        $line =~ s/\r$//;
        $line =~ s/\s*[#;].*$//;
        next if $line =~ /^\s*$/;

        my ($key, $value) = $line =~ /^\s*([A-Za-z_][A-Za-z0-9_]*)\s*[:=]\s*(.*?)\s*$/;
        defined $key or die "Invalid specification line $line_number in $path: $line\n";
        $key = lc $key;
        $allowed{$key} or die "Unsupported specification key '$key' in $path line $line_number\n";
        $raw{$key} = $value;
    }

    for my $required (qw(teeth module thickness)) {
        exists $raw{$required} or die "Missing required specification key '$required' in $path\n";
    }

    my ($basename) = fileparse($path, qr/\.[^.]*/);
    my $module = parse_number($raw{module}, 'module');
    my $addendum = exists $raw{addendum} ? parse_number($raw{addendum}, 'addendum') : $module;
    my $clearance = exists $raw{clearance} ? parse_number($raw{clearance}, 'clearance') : 0.25 * $module;
    my $dedendum = exists $raw{dedendum} ? parse_number($raw{dedendum}, 'dedendum') : $addendum + $clearance;

    my %spec = (
        name           => defined $raw{name} && length $raw{name} ? $raw{name} : $basename,
        teeth          => parse_integer($raw{teeth}, 'teeth'),
        module         => $module,
        thickness      => parse_number($raw{thickness}, 'thickness'),
        pressure_angle => exists $raw{pressure_angle} ? parse_number($raw{pressure_angle}, 'pressure_angle') : 20,
        addendum       => $addendum,
        dedendum       => $dedendum,
        clearance      => $clearance,
        backlash       => exists $raw{backlash} ? parse_number($raw{backlash}, 'backlash') : 0,
        involute_steps => exists $raw{involute_steps} ? parse_integer($raw{involute_steps}, 'involute_steps') : 12,
        arc_steps      => exists $raw{arc_steps} ? parse_integer($raw{arc_steps}, 'arc_steps') : 6,
    );

    $spec{teeth} >= 3 or die "teeth must be at least 3\n";
    $spec{module} > 0 or die "module must be greater than 0\n";
    $spec{thickness} > 0 or die "thickness must be greater than 0\n";
    $spec{pressure_angle} > 0 && $spec{pressure_angle} < 45 or die "pressure_angle must be between 0 and 45 degrees\n";
    $spec{addendum} > 0 or die "addendum must be greater than 0\n";
    $spec{dedendum} > 0 or die "dedendum must be greater than 0\n";
    $spec{backlash} >= 0 or die "backlash must be zero or greater\n";
    $spec{involute_steps} >= 2 or die "involute_steps must be at least 2\n";
    $spec{arc_steps} >= 1 or die "arc_steps must be at least 1\n";

    return \%spec;
}

sub parse_number {
    my ($value, $name) = @_;
    defined $value && $value =~ /^[-+]?(?:\d+(?:\.\d*)?|\.\d+)$/
      or die "$name must be numeric\n";
    return 0 + $value;
}

sub parse_integer {
    my ($value, $name) = @_;
    defined $value && $value =~ /^[-+]?\d+$/
      or die "$name must be an integer\n";
    return int($value);
}

sub build_gear_mesh {
    my ($spec) = @_;

    my $teeth = $spec->{teeth};
    my $module = $spec->{module};
    my $thickness = $spec->{thickness};
    my $pressure_angle = deg_to_rad($spec->{pressure_angle});

    my $pitch_radius = $module * $teeth / 2;
    my $base_radius = $pitch_radius * cos($pressure_angle);
    my $outer_radius = $pitch_radius + $spec->{addendum};
    my $root_radius = $pitch_radius - $spec->{dedendum};
    $root_radius > 0 or die "dedendum is too large for the selected tooth count and module\n";

    my $start_radius = $base_radius > $root_radius ? $base_radius : $root_radius;
    $outer_radius > $start_radius or die "outer radius must be greater than the tooth start radius\n";

    my $tooth_thickness_angle = (PI / $teeth) - ($spec->{backlash} / $pitch_radius);
    $tooth_thickness_angle > 0 or die "backlash is too large for the selected gear size\n";
    my $half_tooth_angle = $tooth_thickness_angle / 2;

    my $pitch_involute_angle = involute_angle_for_radius($pitch_radius, $base_radius);
    my $flank_offset = $half_tooth_angle - $pitch_involute_angle;

    my @tooth_data;
    my $tooth_pitch = 2 * PI / $teeth;
    for my $index (0 .. $teeth - 1) {
        my $center_angle = $index * $tooth_pitch;
        my @base_flank = involute_points($base_radius, $start_radius, $outer_radius, $spec->{involute_steps});
        my @low_flank = map { rotate_point(mirror_across_x($_), $center_angle - $flank_offset) } @base_flank;
        my @high_flank = map { rotate_point($_, $center_angle + $flank_offset) } @base_flank;

        push @tooth_data, {
            low              => \@low_flank,
            high             => \@high_flank,
            low_start_angle  => point_angle($low_flank[0]),
            high_start_angle => point_angle($high_flank[0]),
            low_outer_angle  => point_angle($low_flank[-1]),
            high_outer_angle => point_angle($high_flank[-1]),
        };
    }

    my @outline;
    for my $index (0 .. $#tooth_data) {
        my $current = $tooth_data[$index];
        my $next = $tooth_data[($index + 1) % @tooth_data];

        if ($start_radius > $root_radius + 1e-9) {
            push @outline, polar_point($root_radius, $current->{low_start_angle});
            push @outline, @{$current->{low}};
        }
        else {
            push @outline, @{$current->{low}};
        }

        push @outline,
          arc_points($outer_radius, $current->{low_outer_angle}, $current->{high_outer_angle}, $spec->{arc_steps}, 0, 1);

        my @descending_high = reverse @{$current->{high}};
        shift @descending_high;
        push @outline, @descending_high;

        if ($start_radius > $root_radius + 1e-9) {
            push @outline, polar_point($root_radius, $current->{high_start_angle});
        }

        push @outline,
          arc_points($root_radius, $current->{high_start_angle}, $next->{low_start_angle}, $spec->{arc_steps}, 0, 0);
    }

    @outline = dedupe_points(@outline);
    polygon_area(@outline) > 0 or @outline = reverse @outline;

    my @triangles;
    my $count = scalar @outline;
    for my $i (0 .. $count - 1) {
        my $a = $outline[$i];
        my $b = $outline[($i + 1) % $count];

        push @triangles,
          orient_triangle_by_axis(
            [ [ 0, 0, $thickness ], [ $a->{x}, $a->{y}, $thickness ], [ $b->{x}, $b->{y}, $thickness ] ],
            'z',
            1,
          ),
          orient_triangle_by_axis(
            [ [ 0, 0, 0 ], [ $b->{x}, $b->{y}, 0 ], [ $a->{x}, $a->{y}, 0 ] ],
            'z',
            0,
          ),
          orient_side_triangle(
            [ [ $a->{x}, $a->{y}, 0 ], [ $b->{x}, $b->{y}, 0 ], [ $b->{x}, $b->{y}, $thickness ] ] ),
          orient_side_triangle(
            [ [ $a->{x}, $a->{y}, 0 ], [ $b->{x}, $b->{y}, $thickness ], [ $a->{x}, $a->{y}, $thickness ] ] );
    }

    return {
        name      => sanitize_name($spec->{name}),
        triangles => \@triangles,
    };
}

sub involute_points {
    my ($base_radius, $start_radius, $outer_radius, $steps) = @_;
    my $start_t = involute_parameter_for_radius($start_radius, $base_radius);
    my $end_t = involute_parameter_for_radius($outer_radius, $base_radius);

    my @points;
    for my $i (0 .. $steps - 1) {
        my $ratio = $steps == 1 ? 0 : $i / ($steps - 1);
        my $t = $start_t + ($end_t - $start_t) * $ratio;
        push @points, involute_point($base_radius, $t);
    }
    return @points;
}

sub involute_point {
    my ($base_radius, $t) = @_;
    return {
        x => $base_radius * (cos($t) + $t * sin($t)),
        y => $base_radius * (sin($t) - $t * cos($t)),
    };
}

sub involute_parameter_for_radius {
    my ($radius, $base_radius) = @_;
    return 0 if $radius <= $base_radius;
    return sqrt(($radius / $base_radius) ** 2 - 1);
}

sub involute_angle_for_radius {
    my ($radius, $base_radius) = @_;
    my $t = involute_parameter_for_radius($radius, $base_radius);
    return $t - atan2($t, 1);
}

sub arc_points {
    my ($radius, $start_angle, $end_angle, $segments, $include_start, $include_end) = @_;
    my $span = $end_angle - $start_angle;
    $span += 2 * PI while $span <= 0;

    my @points;
    for my $step (0 .. $segments) {
        next if !$include_start && $step == 0;
        next if !$include_end && $step == $segments;
        my $angle = $start_angle + $span * ($step / $segments);
        push @points, polar_point($radius, $angle);
    }
    return @points;
}

sub dedupe_points {
    my @points = @_;
    my @deduped;
    for my $point (@points) {
        if (@deduped) {
            my $previous = $deduped[-1];
            next if distance_squared($previous, $point) < 1e-12;
        }
        push @deduped, $point;
    }

    if (@deduped > 1 && distance_squared($deduped[0], $deduped[-1]) < 1e-12) {
        pop @deduped;
    }
    return @deduped;
}

sub polygon_area {
    my @points = @_;
    my $area = 0;
    for my $i (0 .. $#points) {
        my $a = $points[$i];
        my $b = $points[($i + 1) % @points];
        $area += ($a->{x} * $b->{y}) - ($b->{x} * $a->{y});
    }
    return $area / 2;
}

sub point_angle {
    my ($point) = @_;
    return atan2($point->{y}, $point->{x});
}

sub polar_point {
    my ($radius, $angle) = @_;
    return {
        x => $radius * cos($angle),
        y => $radius * sin($angle),
    };
}

sub rotate_point {
    my ($point, $angle) = @_;
    my $cos_angle = cos($angle);
    my $sin_angle = sin($angle);
    return {
        x => ($point->{x} * $cos_angle) - ($point->{y} * $sin_angle),
        y => ($point->{x} * $sin_angle) + ($point->{y} * $cos_angle),
    };
}

sub mirror_across_x {
    my ($point) = @_;
    return {
        x => $point->{x},
        y => -$point->{y},
    };
}

sub distance_squared {
    my ($a, $b) = @_;
    return ($a->{x} - $b->{x}) ** 2 + ($a->{y} - $b->{y}) ** 2;
}

sub write_ascii_stl {
    my ($path, $name, $triangles) = @_;
    open my $fh, '>', $path or die "Unable to write $path: $!\n";
    print {$fh} "solid $name\n";

    for my $triangle (@$triangles) {
        my $normal = triangle_normal(@$triangle);
        next if $normal->{length_squared} < 1e-18;

        print {$fh} sprintf(
            "  facet normal %.6f %.6f %.6f\n",
            $normal->{x}, $normal->{y}, $normal->{z},
        );
        print {$fh} "    outer loop\n";
        for my $vertex (@$triangle) {
            print {$fh} sprintf(
                "      vertex %.6f %.6f %.6f\n",
                $vertex->[0], $vertex->[1], $vertex->[2],
            );
        }
        print {$fh} "    endloop\n";
        print {$fh} "  endfacet\n";
    }

    print {$fh} "endsolid $name\n";
    close $fh or die "Unable to finalize $path: $!\n";
}

sub orient_triangle_by_axis {
    my ($triangle, $axis, $want_positive) = @_;
    my $normal = triangle_normal(@$triangle);
    my $value = $normal->{$axis};

    if (($want_positive && $value < 0) || (!$want_positive && $value > 0)) {
        @$triangle = ($triangle->[0], $triangle->[2], $triangle->[1]);
    }

    return $triangle;
}

sub orient_side_triangle {
    my ($triangle) = @_;
    my $normal = triangle_normal(@$triangle);
    my $mid_x = ($triangle->[0][0] + $triangle->[1][0] + $triangle->[2][0]) / 3;
    my $mid_y = ($triangle->[0][1] + $triangle->[1][1] + $triangle->[2][1]) / 3;
    my $dot = $normal->{x} * $mid_x + $normal->{y} * $mid_y;

    if ($dot < 0) {
        @$triangle = ($triangle->[0], $triangle->[2], $triangle->[1]);
    }

    return $triangle;
}

sub triangle_normal {
    my ($a, $b, $c) = @_;
    my @u = ($b->[0] - $a->[0], $b->[1] - $a->[1], $b->[2] - $a->[2]);
    my @v = ($c->[0] - $a->[0], $c->[1] - $a->[1], $c->[2] - $a->[2]);

    my $x = $u[1] * $v[2] - $u[2] * $v[1];
    my $y = $u[2] * $v[0] - $u[0] * $v[2];
    my $z = $u[0] * $v[1] - $u[1] * $v[0];
    my $length_squared = $x * $x + $y * $y + $z * $z;

    return {
        x              => 0,
        y              => 0,
        z              => 0,
        length_squared => 0,
    } if $length_squared == 0;

    my $length = sqrt($length_squared);
    return {
        x              => $x / $length,
        y              => $y / $length,
        z              => $z / $length,
        length_squared => $length_squared,
    };
}

sub sanitize_name {
    my ($name) = @_;
    $name =~ s/[^A-Za-z0-9_.-]+/_/g;
    return length $name ? $name : 'gear';
}

sub deg_to_rad {
    my ($degrees) = @_;
    return $degrees * PI / 180;
}
