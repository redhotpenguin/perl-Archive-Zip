#!/usr/bin/perl

# See https://github.com/redhotpenguin/perl-Archive-Zip/blob/master/t/README.md
# for a short documentation on the Archive::Zip test infrastructure.

use strict;

BEGIN { $^W = 1; }

use Cwd;
use File::Basename qw(fileparse);
use File::Spec;
use File::Path qw(make_path);
use Test::More tests => 68;

use Archive::Zip qw(:ERROR_CODES);

use lib 't';
use common;

# This test changes working directory into temporary directories a few times;
# save the initial path and change back to it at the end in order to avoid
# frustrating automatic cleanup of these directories (`cannot remove path when
# cwd is ...` from `File::Temp`).
my $init_cwd;
BEGIN { $init_cwd = Cwd::cwd; }
END { chdir($init_cwd); }

# These tests check for CVE-2018-10860 vulnerabilities.
# If an archive contains a symlink and then a file that traverses that symlink,
# extracting the archive tree could write into an abitrary file selected by
# the symlink value.
# Another issue is if an archive contains a file whose path component refers
# to a parent directory. Then extracting that file could write into a file
# out of current working directory subtree.
# These tests check extracting of these files is refused and that they are
# indeed not created.

my ($existed, $ret, $zip, $allowed_file, $forbidden_file);

# Change working directory to a temporary directory because some tested
# functions operate there and we need prepared symlinks there.
ok(chdir testPath(), "Working directory changed");

# Symlink tests make sense only if a file system supports them.
my $symlinks_not_supported;
{
    my $link = testPathInit('trylink') or BAIL_OUT("Failed to create parent directory of `trylink`: $!");
    $symlinks_not_supported = !eval { symlink('.', $link) };
    unlink($link);
}

# Case 1:
#   link-dir -> /tmp
#   link-dir/gotcha-linkdir
# should not write into /tmp/gotcha-linkdir file.
SKIP: {
    skip 'Symbolic links are not supported', 20 if $symlinks_not_supported;

    # Extracting an archive tree must fail
    $zip = Archive::Zip->new();
    isa_ok($zip, 'Archive::Zip');
    azok($zip->read(dataPath('link-dir.zip', PATH_ABS)), 'Archive read');
    $existed = -e File::Spec->catfile('', 'tmp', 'gotcha-linkdir');
    $ret = eval { $zip->extractTree() };
    azis($ret, AZ_ERROR,
         qr/Could not extract .* safely: .* is an existing symbolic link/,
         'Tree extraction aborted');
    SKIP: {
        skip 'A canary file existed before the test', 1 if $existed;
        ok(! -e File::Spec->catfile('link-dir', 'gotcha-linkdir'),
           'A file was not created in a symlinked directory');
    }
    ok(unlink(File::Spec->catfile('link-dir')), 'link-dir removed');

    # The same applies to extracting an archive member without an explicit
    # local file name. It must abort.
    my $link = 'link-dir';
    ok(symlink('.', $link), 'A symlink to a directory created');
    $forbidden_file = File::Spec->catfile($link, 'gotcha-linkdir');
    $existed = -e $forbidden_file;
    $ret = eval { $zip->extractMember('link-dir/gotcha-linkdir') };
    azis($ret, AZ_ERROR,
         qr/Could not extract .* safely: .* is an existing symbolic link/,
         'Member extraction without a local name aborted');
    SKIP: {
        skip 'A canary file existed before the test', 1 if $existed;
        ok(! -e $forbidden_file,
           'A file was not created in a symlinked directory');
    }

    # But allow extracting an archive member into a supplied file name
    $allowed_file = File::Spec->catfile($link, 'file');
    $ret = eval { $zip->extractMember('link-dir/gotcha-linkdir', $allowed_file) };
    azok($ret, 'Member extraction passed');
    ok(-e $allowed_file, 'File created');
    ok(unlink($allowed_file), 'File removed');
    ok(unlink($link), 'A symlink to a directory removed');

    # And allow extracting a tree into a destination path that is a symlink to
    # a directory.
    ok(symlink('.', $link), "Ensured that $link is a symlink");
    my $zip_safe = Archive::Zip->new();
    isa_ok($zip_safe, 'Archive::Zip');
    azok($zip_safe->read(dataPath('simple.zip', PATH_ABS)), 'Archive read');
    $ret = eval { $zip_safe->extractTree({ zipName => $link }) };
    azok($ret, 'Tree extraction to destination that is a symlink to a directory passed');

    # And allow extracting a tree into a destination path that is a child path
    # of a symlink to a directory.
    ok(unlink $link, "Removed $link");
    ok(symlink('.', $link), "Ensured that $link is a symlink");
    my $link_subpath = File::Spec->catdir($link, 'sub/path');
    ok(make_path($link_subpath), "Created directory $link_subpath");
    $ret = eval { $zip_safe->extractTree({ zipName => $link_subpath }) };
    azok($ret, 'Extraction to destination that is a child of a symlink to a directory passed');
}

# Case 2:
#   unexisting/../../../../../tmp/gotcha-dotdot-unexistingpath
# should not write into ../../../../tmp/gotcha-dotdot-unexistingpath,
# that is, /tmp/gotcha-dotdot-unexistingpath file if CWD is not deeper
# than 4 directories.
$zip = Archive::Zip->new();
isa_ok($zip, 'Archive::Zip');
azok($zip->read(dataPath('dotdot-from-unexistant-path.zip', PATH_ABS)), 'Archive read');
$forbidden_file = File::Spec->catfile('..', '..', '..', '..', 'tmp', 'gotcha-dotdot-unexistingpath');
SKIP: {
    skip "No /tmp on Windows", 2 if $^O eq 'MSWin32';

    $existed = -e $forbidden_file;
    $ret = eval { $zip->extractTree() };
    azis($ret, AZ_ERROR,
         qr/Could not extract .* safely: a parent directory is used/,
         'Tree extraction aborted');
    SKIP: {
        skip 'A canary file existed before the test', 1 if $existed;
        ok(! -e $forbidden_file, 'A file was not created in a parent directory');
    }
}

# The same applies to extracting an archive member without an explicit local
# file name. It must abort.
$existed = -e $forbidden_file;
$ret = eval { $zip->extractMember('unexisting/../../../../../tmp/gotcha-dotdot-unexistingpath') };
azis($ret, AZ_ERROR,
     qr/Could not extract .* safely: a parent directory is used/,
     'Member extraction without a local name aborted');
SKIP: {
    skip 'A canary file existed before the test', 1 if $existed;
    ok(! -e $forbidden_file, 'A file was not created in a parent directory');
}

# But allow extracting an archive member into a supplied file name
ok(mkdir('directory'), 'Directory created');
$allowed_file = File::Spec->catfile('directory', '..', 'file');
$ret = eval { $zip->extractMember('unexisting/../../../../../tmp/gotcha-dotdot-unexistingpath', $allowed_file) };
azok($ret, 'Member extraction passed');
ok(-e $allowed_file, 'File created');
ok(unlink($allowed_file), 'File removed');

# Case 3:
#   link-file -> /tmp/gotcha-samename
#   link-file
# should not write into /tmp/gotcha-samename. It must abort. (Or replace
# the symlink in more relaxed mode in the future.)
SKIP: {
    skip 'Symbolic links are not supported', 18 if $symlinks_not_supported;

    # Extracting an archive tree must fail
    $zip = Archive::Zip->new();
    isa_ok($zip, 'Archive::Zip');
    azok($zip->read(dataPath('link-samename.zip', PATH_ABS)), 'Archive read');
    $existed = -e File::Spec->catfile('', 'tmp', 'gotcha-samename');
    $ret = eval { $zip->extractTree() };
    azis($ret, AZ_ERROR,
         qr/Could not extract .* safely: .* is an existing symbolic link/,
         'Tree extraction aborted');
    SKIP: {
        skip 'A canary file existed before the test', 1 if $existed;
        ok(! -e File::Spec->catfile('', 'tmp', 'gotcha-samename'),
           'A file was not created through a symlinked file');
    }
    ok(unlink(File::Spec->catfile('link-file')), 'link-file removed');

    # The same applies to extracting an archive member using extractMember()
    # without an explicit local file name. It must abort.
    my $link = 'link-file';
    my $target = 'target';
    ok(symlink($target, $link), 'A symlink to a file created');
    $forbidden_file = File::Spec->catfile($target);
    $existed = -e $forbidden_file;
    # Select a member by order due to same file names.
    my $member = ${[$zip->members]}[1];
    ok($member, 'A member to extract selected');
    $ret = eval { $zip->extractMember($member) };
    azis($ret, AZ_ERROR,
         qr/Could not extract .* safely: .* is an existing symbolic link/,
         'Member extraction using extractMember() without a local name aborted');
    SKIP: {
        skip 'A canary file existed before the test', 1 if $existed;
        ok(! -e $forbidden_file,
           'A symlinked target file was not created');
    }

    # But allow extracting an archive member using extractMember() into
    # a supplied file name.
    $allowed_file = $target;
    $ret = eval { $zip->extractMember($member, $allowed_file) };
    azok($ret, 'Member extraction using extractMember() passed');
    ok(-e $allowed_file, 'File created');
    ok(unlink($allowed_file), 'File removed');

    # The same applies to extracting an archive member using
    # extractMemberWithoutPaths() without an explicit local file name.
    # It must abort.
    $existed = -e $forbidden_file;
    # Select a member by order due to same file names.
    $ret = eval { $zip->extractMemberWithoutPaths($member) };
    azis($ret, AZ_ERROR,
         qr/Could not extract .* safely: .* is an existing symbolic link/,
         'Member extraction using extractMemberWithoutPaths() without a local name aborted');
    SKIP: {
        skip 'A canary file existed before the test', 1 if $existed;
        ok(! -e $forbidden_file,
           'A symlinked target file was not created');
    }

    # But allow extracting an archive member using extractMemberWithoutPaths()
    # into a supplied file name.
    $allowed_file = $target;
    $ret = eval { $zip->extractMemberWithoutPaths($member, $allowed_file) };
    azok($ret, 'Member extraction using extractMemberWithoutPaths() passed');
    ok(-e $allowed_file, 'File created');
    ok(unlink($allowed_file), 'File removed');
    ok(unlink($link), 'A symlink to a file removed');
}

# Case 4: allow traversals in the destination path when extracting a tree.
$zip = Archive::Zip->new();
isa_ok($zip, 'Archive::Zip');
azok($zip->read(dataPath('simple.zip', PATH_ABS)), 'Archive read');
testDirInit('nested/extract/path') or BAIL_OUT("Failed to create extraction path: $!");
ok(chdir testPath('nested'), "Working directory changed");
for my $dest (qw(../nested/extract/path extract/../extract/path extract/path/../path)) {
    $ret = eval { $zip->extractTree({ zipName => $dest }) };
    azok($ret, "Tree extraction to $dest passed");
}

# Case 5: absolute member names must not be extracted to that absolute path
# when extractMember() or extractMemberWithoutPaths() is used without a local
# name. Reported by Indra Setiawan against 1.68.
ok(chdir $init_cwd, "Working directory restored");
testDirInit('absolute/cwd') or BAIL_OUT("Failed to create directory: $!");
testDirInit('absolute/outside') or BAIL_OUT("Failed to create directory: $!");
ok(chdir testPath('absolute/cwd'), "Working directory changed");
{
    my $outside = File::Spec->rel2abs(testPath('absolute/outside', PATH_ABS));
    my $inside  = File::Spec->rel2abs('inside');
    (my $outside_zip = File::Spec->catfile($outside, 'pwned.txt')) =~ s{\\}{/}g;
    (my $inside_zip  = File::Spec->catfile($inside,  'pwned.txt')) =~ s{\\}{/}g;

    for my $case ([$outside_zip, 'outside the working directory'],
                  [$inside_zip,  'inside the working directory']) {
        my ($memberName, $where) = @$case;
        my $target = Archive::Zip::_asLocalName($memberName);
        $existed = -e $target;
        $zip = Archive::Zip->new();
        my $member = $zip->addString('PWNED', 'x.txt');
        $member->fileName($memberName);

        $ret = eval { $zip->extractMember($member) };
        azis($ret, AZ_ERROR, qr/Could not extract .* safely: absolute paths are not allowed/,
             "extractMember() refuses absolute member name $where");
        SKIP: {
            skip 'Target existed before the test', 1 if $existed;
            ok(! -e $target, "Absolute target $where was not created");
        }
    }

    # Drive-qualified names only mean something on DOS-like systems.
    SKIP: {
        skip 'Volume names apply only to DOS-like systems', 2
          unless $^O =~ /^(MSWin32|cygwin|dos|os2)$/;
        for my $memberName ('C:pwned.txt', 'C:/pwned.txt') {
            $zip = Archive::Zip->new();
            my $member = $zip->addString('PWNED', 'x.txt');
            $member->fileName($memberName);
            $ret = eval { $zip->extractMember($member) };
            azis($ret, AZ_ERROR, qr/absolute paths are not allowed/,
                 "extractMember() refuses volume-qualified name $memberName");
        }
    }

    # An explicit local name is the caller's choice and is still honoured.
    $zip = Archive::Zip->new();
    my $member = $zip->addString('OK', 'x.txt');
    $member->fileName($outside_zip);
    my $explicit = File::Spec->catfile($outside, 'explicit.txt');
    $ret = eval { $zip->extractMember($member, $explicit) };
    azok($ret, 'extractMember() with an explicit local name passed');
    ok(-e $explicit, 'Explicitly named file created');
    ok(unlink($explicit), 'Explicitly named file removed');

    # extractTree() keeps an absolute member name under the destination.
    $zip = Archive::Zip->new();
    $member = $zip->addString('OK', 'x.txt');
    $member->fileName($outside_zip);
    $ret = eval { $zip->extractTree('', 'tree') };
    if ($^O =~ /^(MSWin32|cygwin|dos|os2)$/) {
        # A drive-qualified name such as D:/x cannot be created under the
        # destination, so extraction fails; what matters is that it does not
        # escape the destination.
        note("extractTree() on this platform: " . (defined $ret ? "status $ret" : "died: $@"));
        pass('extractTree() with a volume-qualified member name did not succeed outside the destination');
    }
    else {
        azok($ret, 'extractTree() with an absolute member name passed');
    }
    ok(! -e Archive::Zip::_asLocalName($outside_zip),
       'extractTree() did not write to the absolute path');
}
