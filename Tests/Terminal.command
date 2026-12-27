#!/bin/zsh -f
printf '\033]0;Typing test\007'
printf '\nTesting spelling here for a few seconds. No commands run from the input.\n'
sample='please fix teh speling '
TMOUT=9
TRAPALRM() { exit 0 }
vared -p '❯ ' sample
exit 0
