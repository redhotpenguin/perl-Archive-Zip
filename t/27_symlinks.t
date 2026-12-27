#!/usr/bin/perl

# See https://github.com/redhotpenguin/perl-Archive-Zip/blob/master/t/README.md
# for a short documentation on the Archive::Zip test infrastructure.

use strict;

BEGIN { $^W = 1; }

use Test::More;

use Archive::Zip qw(:ERROR_CODES);

use lib 't';
use common;

# Test symbolic link extraction

my $ZIP_FILE = dataPath('symlink.zip');
my $SYM_LINK = testPath('some', 'dir', 'symlink');

# Symlink tests make sense only if a file system supports them.
my $symlinks_not_supported;
{
    my $link = testPath('trylink');
    $symlinks_not_supported = !eval { symlink('.', $link) };
    unlink($link);
}

if ($symlinks_not_supported) {
    plan(skip_all => 'Symlinks not supported.');
} else {
    plan(tests => 27);
}

my $zip = Archive::Zip->new();
isa_ok($zip, 'Archive::Zip');
azok($zip->read($ZIP_FILE), 'Archive read');
my $symlink = $zip->memberNamed('foo/bar/symlink');
isa_ok($symlink, 'Archive::Zip::Member', 'Member found');

# Test method extractToFileNamed
azis($symlink->extractToFileNamed($SYM_LINK), AZ_OK, 'Link extraction (1)');
azis($symlink->extractToFileNamed($SYM_LINK), AZ_IO_ERROR, 'Link extraction failure (1)');
ok(-l $SYM_LINK, 'Symlink (1)');
is(readlink($SYM_LINK), "target", 'Symlink target (1)');
ok(unlink($SYM_LINK), 'Symlink cleanup (1)');

# Test method extractToFileHandle.  Above test already created
# the required directories.
azis($symlink->extractToFileHandle($SYM_LINK), AZ_OK, 'Link extraction (2)');
azis($symlink->extractToFileHandle($SYM_LINK), AZ_IO_ERROR, 'Link extraction failure (2)');
ok(-l $SYM_LINK, 'Symlink (2)');
is(readlink($SYM_LINK), "target", 'Symlink target (2)');
ok(unlink($SYM_LINK), 'Symlink cleanup (2)');

# Test symlink creation during tree extraction
azis($zip->extractTree('', testPath()), AZ_OK, 'Tree extraction');
ok(-l testPath('foo', 'bar', 'symlink'), 'Symlink (3)');
is(readlink(testPath('foo', 'bar', 'symlink')), 'target', 'Symlink target (3)');

# Writing an archive that contains a symbolic link member must store the
# link target as the member data.  It must not try to create a symbolic
# link named after the output file handle.
sub symlinks_in_cwd {
    opendir(my $dh, '.') or die "Can't open cwd: $!";
    my @links = sort grep { -l $_ } readdir($dh);
    closedir($dh);
    return @links;
}

my @links_before = symlinks_in_cwd();
my $REWRITTEN_ZIP = testPath('rewritten_symlink.zip');
azok($zip->writeToFileNamed($REWRITTEN_ZIP), 'Write archive with symlink member (1)');
is_deeply([symlinks_in_cwd()], \@links_before, 'No stray symlink created while writing (1)');

my $zip2 = Archive::Zip->new();
azok($zip2->read($REWRITTEN_ZIP), 'Read rewritten archive (1)');
my $symlink2 = $zip2->memberNamed('foo/bar/symlink');
isa_ok($symlink2, 'Archive::Zip::Member', 'Rewritten symlink member found');
ok($symlink2->isSymbolicLink(), 'Rewritten member is a symlink');
is(scalar($symlink2->contents()), 'target', 'Rewritten member data is the link target');

# Same with a symlink member made from a string, followed by a regular member
my $zip3 = Archive::Zip->new();
my $link3 = $zip3->addString('a.txt', 'a.lnk');
$link3->{externalFileAttributes} = 0xA1FF0000;
$zip3->addString('after the link', 'b.txt');
my $STRING_ZIP = testPath('string_symlink.zip');
azok($zip3->writeToFileNamed($STRING_ZIP), 'Write archive with symlink member (2)');
is_deeply([symlinks_in_cwd()], \@links_before, 'No stray symlink created while writing (2)');

my $zip4 = Archive::Zip->new();
azok($zip4->read($STRING_ZIP), 'Read rewritten archive (2)');
is(scalar($zip4->memberNamed('a.lnk')->contents()), 'a.txt', 'Link target kept as member data');
is(scalar($zip4->memberNamed('b.txt')->contents()), 'after the link', 'Member after the link is intact');
