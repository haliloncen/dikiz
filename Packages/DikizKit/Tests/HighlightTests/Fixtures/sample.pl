#!/usr/bin/perl
use strict;
use warnings;

my %seen;
while (my $line = <STDIN>) {
    chomp $line;
    $seen{$line}++ if $line =~ /^\w+$/;
}
print "$_: $seen{$_}\n" for sort keys %seen;
