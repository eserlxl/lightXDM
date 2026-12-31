# Turns the TTY1 start block of this version, in any of the three shells, into the one of v1.7.0 and v1.7.1. The checksums
# of the released blocks prove the result, so whoever changes the block again takes that change out here as well.
s/ --start-locked sets$//
/# LIGHTXDM_START_LOCKED=1 to skip it/d
s/if (( asked != 0 )) && \[\[ -z .*_LOCKED:-} && ( \(.*\) ) \]\]/if [[ \1 ]]/
/# The package keeps a record of the starts/,/^$/d
/# The desktop takes the place of the login shell/,/setsid -f /d
/# Somebody who answered/d
s/if (( asked != 0 )) && \[\[ -n /if [[ -n /
/# Somebody chose one start with empty settings/d
/_lightxdm_empty=/,+2d
/set -l _lightxdm_empty/,/end/d
s/ _lightxdm_empty / /
