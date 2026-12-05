#!/usr/bin/env bash
set -euo pipefail

image="${1:?Expected an ECR image URI with its digest}"
: "${ECS_CLUSTER:=timecapsule-dev}"
: "${ECS_SERVICE:=timecapsule-dev-web}"
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT

describe_service() {
    aws ecs describe-services --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE" \
        --query 'services[0]' --output json
}

# Bootstrap publishes the first image before CloudFormation can create the service.
for attempt in {1..40}; do
    before=$(describe_service)
    if jq -e '.status == "ACTIVE" and .desiredCount == 2' <<< "$before" >/dev/null; then
        break
    fi
    sleep 15
done
jq -e '.status == "ACTIVE" and .desiredCount == 2' <<< "$before" >/dev/null
current=$(jq -er '.taskDefinition' <<< "$before")
aws ecs describe-task-definition --task-definition "$current" --query taskDefinition --output json |
    jq --arg image "$image" '
      del(.taskDefinitionArn,.revision,.status,.requiresAttributes,.compatibilities,.registeredAt,.registeredBy,.deregisteredAt)
      | (.containerDefinitions[] | select(.name == "web").image) = $image
    ' > "$tmp/task.json"
revision=$(aws ecs register-task-definition --cli-input-json "file://$tmp/task.json" \
    --query taskDefinition.taskDefinitionArn --output text)

jq '.networkConfiguration' <<< "$before" > "$tmp/network.json"
printf '%s\n' '{"containerOverrides":[{"name":"web","command":["php","bin/init-db.php"]}]}' > "$tmp/override.json"
migration=$(aws ecs run-task --cluster "$ECS_CLUSTER" --launch-type FARGATE --task-definition "$revision" \
    --network-configuration "file://$tmp/network.json" --overrides "file://$tmp/override.json" \
    --query 'tasks[0].taskArn' --output text)
[[ "$migration" == arn:* ]]
aws ecs wait tasks-stopped --cluster "$ECS_CLUSTER" --tasks "$migration"
exit_code=$(aws ecs describe-tasks --cluster "$ECS_CLUSTER" --tasks "$migration" --output json |
    jq -r '.tasks[0].containers[] | select(.name == "web").exitCode')
if [[ "$exit_code" != 0 ]]; then
    printf 'Schema migration failed. Exit code: %s\n' "$exit_code" >&2
    exit 1
fi

aws ecs update-service --cluster "$ECS_CLUSTER" --service "$ECS_SERVICE" \
    --task-definition "$revision" --query service.serviceName --output text

# The waiter also succeeds after a rollback. Confirm the intended revision explicitly.
if ! aws ecs wait services-stable --cluster "$ECS_CLUSTER" --services "$ECS_SERVICE"; then
    describe_service | jq -r '.events[:6][]?.message' | sed -E 's/[0-9]{12}/ACCOUNT/g' >&2
    exit 1
fi
final=$(describe_service)
if ! jq -e --arg wanted "$revision" '
    .runningCount == 2 and
    any(.deployments[]; .status == "PRIMARY" and .taskDefinition == $wanted and .rolloutState == "COMPLETED")
' <<< "$final" >/dev/null; then
    printf 'ECS did not release revision %s.\n' "${revision##*:}" >&2
    jq -r '.events[:6][]?.message' <<< "$final" | sed -E 's/[0-9]{12}/ACCOUNT/g' >&2
    exit 1
fi
printf 'Released ECS revision %s with two running tasks.\n' "${revision##*:}"
