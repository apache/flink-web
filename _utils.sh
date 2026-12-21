#!/usr/bin/env bash
################################################################################
#  Licensed to the Apache Software Foundation (ASF) under one
#  or more contributor license agreements.  See the NOTICE file
#  distributed with this work for additional information
#  regarding copyright ownership.  The ASF licenses this file
#  to you under the Apache License, Version 2.0 (the
#  "License"); you may not use this file except in compliance
#  with the License.  You may obtain a copy of the License at
#
#      http://www.apache.org/licenses/LICENSE-2.0
#
#  Unless required by applicable law or agreed to in writing, software
#  distributed under the License is distributed on an "AS IS" BASIS,
#  WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
#  See the License for the specific language governing permissions and
# limitations under the License.
################################################################################

git submodule update --init --recursive

function prepareDocBuild {
  # Remove old content folder and create new one
  rm -r -f content && mkdir content
}

function finalizeDocBuild {
  # Move newly generated static HTML to the content serving folder
  mv docs/target/* content

  # Copy quickstarts, rewrite rules and Google Search Console identifier
  cp -r _include/. content
  inlineQuickstartParameters
}

# The quickstart scripts read their defaults from docs/config.toml through q/_utils.sh, which only
# works in a checkout of this repository. Write the values into the copies that the website serves.
function inlineQuickstartParameters {
  local script name value
  for script in content/q/*.sh; do
    [[ "${script}" == content/q/_utils.sh ]] && continue
    for name in $(grep -o "\$(extract_parameter '[A-Za-z]*')" "${script}" | cut -d"'" -f2 | sort -u); do
      value="$(awk -F'"' '/^[ ]*'"${name}"'[ ]*=[ ]*"/{print $2}' docs/config.toml)"
      if [[ ! "${value}" =~ ^[A-Za-z0-9._-]+$ ]]; then
        echo "No single version value for ${name} in docs/config.toml: '${value}'" >&2
        exit 1
      fi
      sed -i.bak "s/\$(extract_parameter '${name}')/${value}/g" "${script}"
    done
    sed -i.bak '/^source "$(dirname "$0")"\/_utils.sh$/d' "${script}"
    rm -f "${script}.bak"
    if grep -q 'extract_parameter\|_utils\.sh' "${script}"; then
      echo "Could not inline the parameters of ${script}" >&2
      exit 1
    fi
  done
}