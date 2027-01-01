#!/bin/sh
# Runs all unit specs. node_management_enroll is a single resource that dispatches on the platform
# when its actions run, so every platform can be converged in one rspec process.
cd "$(dirname "$0")/.." || exit 1
chef exec rspec spec/unit
