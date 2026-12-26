#!/bin/bash
# The web pages' own JavaScript (mixer, Talent Cue, Prompter) against a fake page. Needs node.
#   bash tests/webpages/run.sh
set -e
cd "$(dirname "$0")/../.."
node --test tests/webpages/pages.test.js
