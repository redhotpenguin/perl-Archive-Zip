#!/usr/bin/perl

# See https://github.com/redhotpenguin/perl-Archive-Zip/blob/master/t/README.md
# for a short documentation on the Archive::Zip test infrastructure.

use strict;

BEGIN { $^W = 1; }

use Test::More tests => 110;

use Archive::Zip qw();
use Archive::Zip::MemberRead;

use lib 't';
use common;

my $nl = $^O eq 'MSWin32' ? "\r\n" : "\n";

# normalize newlines for the platform we are running on
sub norm_nl($) { local $_ = shift; s/\r?\n/$nl/g; return $_; }

my $data = norm_nl(<<"EOF");
One Line
Two Lines
</tag>
Three Lines
Four Lines
Five Lines
</tag>
Quant
Bant
</tag>
Zapta
EOF

my $zip;
{
    my $filename = testPath("member_read_xml_like1.zip");
    $zip = new Archive::Zip;

    isa_ok($zip, "Archive::Zip", "Testing that \$zip is an Archive::Zip");
    isa_ok($zip->addString($data, "string.txt"), "Archive::Zip::Member");

    azok($zip->writeToFileNamed($filename));
}

{
    # Testing for normal line-based reading.

    my $member = $zip->memberNamed("string.txt");
    my $fh     = $member->readFileHandle();

    ok($fh, "Filehandle is valid");

    is($fh->getline(), "One Line",
        "Testing the first line in a normal read.");

    is($fh->getline(), "Two Lines",
        "Testing the second line in a normal read.");
}

{
    # Testing for setting the input record separator of the Perl
    # global variable.

    local $/ = "</tag>\n";

    my $member = $zip->memberNamed("string.txt");
    my $fh     = $member->readFileHandle();

    ok($fh, "Filehandle is valid");

    is(
        $fh->getline(),
        norm_nl("One Line\nTwo Lines\n"),
        "Testing the first \"line\" when \$/ is set."
    );

    is(
        $fh->getline(),
        norm_nl("Three Lines\nFour Lines\nFive Lines\n"),
        "Testing the second \"line\" when \$/ is set."
    );
}

{
    # Testing for setting input_record_separator in the filehandle.

    my $member = $zip->memberNamed("string.txt");
    my $fh     = $member->readFileHandle();

    ok($fh, "Filehandle is valid");

    $fh->input_record_separator("</tag>\n");

    is(
        $fh->getline(),
        norm_nl("One Line\nTwo Lines\n"),
        "Testing the first line when input_record_separator is set."
    );

    is(
        $fh->getline(),
        norm_nl("Three Lines\nFour Lines\nFive Lines\n"),
        "Testing the second line when input_record_separator is set."
    );
}

{
    # Test setting both input_record_separator in the filehandle
    # and in Perl.

    local $/ = "</t";

    my $member = $zip->memberNamed("string.txt");
    my $fh     = $member->readFileHandle();

    ok($fh, "Filehandle is valid");

    $fh->input_record_separator(" ");

    is($fh->getline(), "One",
        "Testing the first \"line\" in a both set read");

    is($fh->getline(), norm_nl("Line\nTwo"),
        "Testing the second \"line\" in a both set read.");
}

{
    for my $sep ('.', '[', '(', '.[') {
        my $sample = join($sep, 'a', 'b', 'c');
        for my $mode (
            ['default', [], 0],
            ['empty options', [{}], 0],
            ['strip ending', [{preserve_line_ending => 0}], 0],
            ['keep ending', [{preserve_line_ending => 1}], 1]
          ) {
            my ($name, $args, $keep) = @$mode;
            my $label = "$sep separator, $name";
            my $archive = Archive::Zip->new();
            my $fh = $archive->addString($sample, 'records.txt')->readFileHandle();
            $fh->input_record_separator($sep);
            $fh->buffer_size(2);
            my @lines;
            my $ok = eval {
                while (defined(my $line = $fh->getline(@$args))) {
                    push @lines, $line;
                }
                1;
            };
            ok($ok, "$label: read without error") or diag($@);
            is_deeply(
                \@lines,
                [$keep ? "a$sep" : 'a', $keep ? "b$sep" : 'b', 'c'],
                "$label: literal records"
            );
            is($fh->input_line_number(), 3, "$label: line count");
            $fh->close();
        }
    }
}

{
    my $archive = Archive::Zip->new();
    my $fh = $archive->addString(norm_nl("first\n\n\nsecond"), 'paragraphs.txt')->readFileHandle();
    $fh->input_record_separator('');
    is($fh->getline({preserve_line_ending => 1}), norm_nl("first\n\n\n"),
        'Preserve the actual paragraph separator');
    is($fh->getline({preserve_line_ending => 1}), 'second', 'Final paragraph');
    is($fh->getline({preserve_line_ending => 1}), undef, 'End of paragraphs');
    is($fh->input_line_number(), 2, 'Paragraph count');
    $fh->close();
}

{
    my $archive = Archive::Zip->new();
    my $fh = $archive->addString(norm_nl("first\n0"), 'zero.txt')->readFileHandle();
    is($fh->getline(), 'first', 'First line');
    is($fh->getline(), '0', 'Final unterminated zero');
    is($fh->input_line_number(), 2, 'Zero counts as a line');
    is($fh->getline(), undef, 'End after zero');
    $fh->close();
}

{
    my $archive = Archive::Zip->new();
    my $data = norm_nl("first\nsecond");
    my $fh = $archive->addString($data, 'whole.txt')->readFileHandle();
    $fh->input_record_separator(undef);
    is($fh->getline({preserve_line_ending => 1}), $data, 'Slurp with options');
    is($fh->input_line_number(), 1, 'Slurped record count');
    is($fh->getline({preserve_line_ending => 1}), undef, 'End after slurp');
    $fh->close();
}


{
    local $/ = "\n";
    Archive::Zip::MemberRead->setLineEnd("\r\n");
    for my $endings (
        ['LF', "\n", "\n"],
        ['CRLF', "\r\n", "\r\n"],
        ['mixed', "\r\n", "\n"]
      ) {
        my ($name, $first, $second) = @$endings;
        for my $explicit (0, 1) {
            for my $mode (
                ['default', [], 0],
                ['strip ending', [{preserve_line_ending => 0}], 0],
                ['keep ending', [{preserve_line_ending => 1}], 1]
              ) {
                my ($mode_name, $args, $keep) = @$mode;
                my $label = "$name newline, " . ($explicit ? 'explicit' : 'implicit') . ", $mode_name";
                my $archive = Archive::Zip->new();
                my $fh = $archive->addString("a${first}b${second}c", 'newlines.txt')->readFileHandle();
                $fh->input_record_separator("\n") if $explicit;
                $fh->buffer_size(1);
                my @lines;
                while (defined(my $line = $fh->getline(@$args))) {
                    push @lines, $line;
                }
                is_deeply(
                    \@lines,
                    [$keep ? "a$first" : 'a', $keep ? "b$second" : 'b', 'c'],
                    "$label: actual records"
                );
                is($fh->input_line_number(), 3, "$label: line count");
                $fh->close();
            }
        }
    }
    Archive::Zip::MemberRead->setLineEnd($nl);
}
