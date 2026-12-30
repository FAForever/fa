#!/bin/bash

# Simple lua code syntax checker using https://github.com/FAForever/lua-lang
# Assumes that FAF lua is installed as `lua`

had_error=0

run_test() {
  file="$1"

  output="$(lua "$file" 2>&1 |
    sed "s:/dev/fd/[0-9]\+:$file:g")"

  if [[ $output != "" ]]; then
    echo "$output" >/dev/fd/2
    if [[ "$output" == *"FAIL"* || "$output" == *"lua:"* ]]; then
      had_error=1
    fi
  fi
}

# make sure the test files run in the tests directory
run_test "./tests/utility/color.spec.lua"
run_test "./tests/utility/customlobbybalancer.spec.lua"
run_test "./tests/utility/customlobbyconnections.spec.lua"
run_test "./tests/utility/customlobbycontroller.spec.lua"
run_test "./tests/utility/customlobbyoptions.spec.lua"
run_test "./tests/utility/customlobbypatchnotes.spec.lua"
run_test "./tests/utility/customlobbyrules.spec.lua"
run_test "./tests/utility/customlobbyunitcategories.spec.lua"
run_test "./tests/utility/customlobbyunitstats.spec.lua"
run_test "./tests/utility/json.spec.lua"
run_test "./tests/utility/lobbyhooks.spec.lua"
run_test "./tests/utility/moddependencies.spec.lua"
run_test "./tests/utility/stats.spec.lua"
run_test "./tests/utility/string.spec.lua"
run_test "./tests/utility/table.spec.lua"

if [[ $had_error != 0 ]]; then
  echo "Tests returned errors."
  exit $had_error
else
  echo "Tests OK."
fi
