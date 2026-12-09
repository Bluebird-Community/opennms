#!/usr/bin/env bash

MYDIR="$(dirname "$0")"
TOPDIR="$(cd "$MYDIR"; pwd)"

# Invoke Maven through the Apache Maven Wrapper at the repo root; this downloads
# the pinned Maven version on first use and caches it in ~/.m2/wrapper.
MVN="$TOPDIR/mvnw"

set -e
set -o pipefail

JUNIT_PLUGIN_VERSION="$(grep '<maven.testing.plugin.version>' "${TOPDIR}/pom.xml" | sed -e 's,<[^>]*>,,g' -e 's, *,,g')"

# Ensure the JUnit provider is available, because the test run below is offline.
# We swap to another directory so that we don't need to spend time parsing our current pom
(cd /tmp && "$MVN" org.apache.maven.plugins:maven-dependency-plugin::get \
        -DartifactId=surefire-junit4 -DgroupId=org.apache.maven.surefire -Dversion="$JUNIT_PLUGIN_VERSION")

# Now execute the structure plugin if the structure has not been generated yet.
# Maven resolves it through the plugin repositories of the root pom.
STRUCTURE_GRAPH_JSON="target/structure-graph.json"
if [ ! -e $STRUCTURE_GRAPH_JSON ]; then
  "$MVN" org.opennms.maven.plugins:structure-maven-plugin:1.0:structure
else
  echo "Found existing Maven project structure map. Skipping generation."
  echo "(If you have modified the Maven project modules or structure in some way since then delete $STRUCTURE_GRAPH_JSON and run the script again.)"
fi

# Generate the list of tests to run, based on the files that have been changed
python3 .cicd-assets/find-tests/find-tests.py generate-test-lists \
      --output-unit-test-classes=target/surefire_classnames \
      --output-integration-test-classes=target/failsafe_classnames \
      .

# Determine the Maven modules related to the tests we want to run
# (We could technically do this in one step, but we keep it separate to mimic what CI is doing )
cat target/*_classnames | python3 .cicd-assets/find-tests/find-tests.py generate-test-modules \
      --output=target/test_projects \
      .

# Bail if there are no tests to run
if [ ! -s target/test_projects ]; then
  echo "No tests to run."
  exit 0
fi


# Run the tests
"$MVN" \
           -P'!checkstyle' \
           -DupdatePolicy=never \
           -Dbuild.skip.tarball=true \
           -DfailIfNoTests=false \
           -DskipITs=false \
           -o \
           -B \
           -fae \
           -Dtest="$(< target/surefire_classnames paste -s -d, -)" \
           -Dit.test="$(< target/failsafe_classnames paste -s -d, -)" \
           -pl "$(< target/test_projects paste -s -d, -)" \
           "$@" \
           verify
