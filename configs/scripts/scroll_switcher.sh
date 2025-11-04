#!/bin/bash
#xinput get-button-map 12
#1 2 3 4 5 6 7 8 9 10 11 12

MOUSE_ID=12
KEYBOARD_ID=11


SCROLL_UP=4
SCROLL_DOWN=5
LEFT_CLICK=1
TRIGGER_BUTTON=37

NORMAL_MAP=(1 2 3 4 5 6 7 8 9 10 11 12)
CLICK_SCROLL_MAP=(1 2 3 1 1 6 7 8 9 10 11 12)

set_button_map() {
  xinput set-button-map "$MOUSE_ID" "${@}"
}

cleanup() {
  set_button_map "${NORMAL_MAP[@]}"
  exit
}

trap cleanup SIGINT SIGTERM EXIT

echo "Listening for Button 9"
xinput test "$KEYBOARD_ID" | while read -r line; do
  if [[ "$line" =~ "key press   $TRIGGER_BUTTON" ]]; then
    set_button_map "${CLICK_SCROLL_MAP[@]}"
  elif [[ "$line" == "key release $TRIGGER_BUTTON" ]]; then
    set_button_map "${NORMAL_MAP[@]}"
  fi
done
