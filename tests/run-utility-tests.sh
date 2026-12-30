#!/bin/bash

# Simple lua code syntax checker using https://github.com/FAForever/lua-lang
# Assumes that FAF lua is installed as `lua`

# a Lua that is installed on the computer can have set where its packages are, and what it runs first
unset LUA_PATH LUA_CPATH LUA_INIT

had_error=0

run_test() {
  file="$1"

  # An interpreter that can't run is a failure too, sed would hide it
  output="$(set -o pipefail; "${LUA:-lua}" "$file" 2>&1 |
    sed "s:/dev/fd/[0-9]\+:$file:g")" || had_error=1

  if [[ $output != "" ]]; then
    echo "$output" >&2
    if [[ "$output" == *"FAIL"* || "$output" == *"lua:"* ]]; then
      had_error=1
    fi
  fi
}

# make sure the test files run in the tests directory
run_test "./tests/utility/color.spec.lua"
run_test "./tests/utility/json.spec.lua"
run_test "./tests/utility/stats.spec.lua"
run_test "./tests/utility/string.spec.lua"
run_test "./tests/utility/table.spec.lua"

if [[ $had_error != 0 ]]; then
  echo "Tests returned errors."
  exit $had_error
else
  echo "Tests OK."
fi
