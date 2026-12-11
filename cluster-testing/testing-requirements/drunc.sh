#!/bin/bash
set -o pipefail

if [[ $# -ne 3 ]]; then
    echo "Usage: drunc.sh REPO_DIR RESULT_DIR PYTEST_TMPDIR" >&2
    exit 2
fi

repo_dir="$(cd "$1" && pwd)" || exit 1
result_dir="$(mkdir -p "$2" && cd "$2" && pwd)" || exit 1
pytest_tmpdir="$(mkdir -p "$3" && cd "$3" && pwd)" || exit 1

prior_dir="${result_dir}/.prior-junit"
mkdir -p "${prior_dir}" || exit 1
shopt -s nullglob
prior_reports=("${repo_dir}"/*_results.xml)
for report in "${prior_reports[@]}"; do
    mv "${report}" "${prior_dir}/" || exit 1
done

unit_status=0
(
    cd "${repo_dir}" || exit 1
    pytest --junitxml="${result_dir}/drunc_unit_results.xml" \
        --cov=drunc --cov-report="html:${result_dir}/htmlcov"
) || unit_status=$?
if [[ ! -s "${result_dir}/drunc_unit_results.xml" ]]; then
    echo "drunc pytest did not write JUnit XML" >&2
    unit_status=1
fi

(
    cd "${repo_dir}" || exit 1
    # The bundle resolves tests in site-packages, not editable source trees.
    # Restore the workspace's editable install even if setup or testing fails.
    trap 'python -m pip install --quiet --no-deps --no-build-isolation -e "${repo_dir}" \
        || { echo "Failed to restore drunc editable installation" >&2; exit 1; }' EXIT
    python -m pip install --quiet --no-deps --no-build-isolation "${repo_dir}" \
        || { echo "Failed to install drunc for integration-test discovery" >&2; exit 1; }
    # Match drunc's CI working directory and environment setup.
    # shellcheck source=/dev/null
    source scripts/setup_drunc_config_path.sh \
        || { echo "Failed to configure drunc's DAQ database path" >&2; exit 1; }
    # The wrapper selects drunc's internal integration tests.
    # shellcheck source=/dev/null
    source scripts/drunc_integtest_bundle.sh \
        --junit-xml --tmpdir "${pytest_tmpdir}"
)
status=$?

reports=("${repo_dir}"/*_results.xml)
if [[ ${#reports[@]} -eq 0 ]]; then
    echo "drunc integration tests did not write JUnit XML" >&2
    status=1
fi
for report in "${reports[@]}"; do
    mv "${report}" "${result_dir}/" || exit 1
done
for report in "${prior_dir}"/*_results.xml; do
    mv "${report}" "${repo_dir}/" || exit 1
done
rmdir "${prior_dir}" || exit 1

if [[ ${unit_status} -ne 0 ]]; then
    exit "${unit_status}"
fi
exit "${status}"
