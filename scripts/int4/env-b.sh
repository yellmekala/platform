# INT-4b: own project names and ports so the INT-4 stack (8590/8580/8680/5632/5633/8599/8585) and other agents' stacks are untouched.
# Source before the compose and script commands:  set -a; . scripts/int4/env-b.sh; set +a
export INT4_PREFIX=platform-int4b
export INT4_KC_PORT=8790 INT4_DB_PORT=5733 INT4_GW_PORT=8780 INT4_GW_MGMT_PORT=9764 INT4_EKA_PORT=8880 INT4_EKA_DB_PORT=5732
export INT4_EMB_PORT=8799 INT4_APP_PORT=8785 INT4_APP2_PORT=8786
