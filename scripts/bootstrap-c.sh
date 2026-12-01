#!/bin/sh
# The workflows' path to bats _bootstrap until their templates call it (bats-lang/repository-prototype#784, #785; keyword: bootstrap-seed)
# usage: scripts/bootstrap-c.sh <bats-binary> <repository-dir> [out-dir]
exec "$1" _bootstrap "$2" "${3:-bootstrap/c}"
