#!/bin/bash

color=$(xcolor 2>/dev/null)

if [ -n "$color" ]; then
  printf "%s" "$color" | xclip -selection clipboard
  printf "%s" "$color" | xclip -selection primary
fi
