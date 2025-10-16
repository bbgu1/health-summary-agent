#!/bin/bash

# Script to find AWS resources on extended support or approaching extended support
# Usage: ./extended-support-query.sh <aggregator-name> <region> [days]

if [ $# -lt 2 ] || [ $# -gt 3 ]; then
    echo "Usage: $0 <aggregator-name> <region> [days]"
    echo "Example: $0 myaggregator us-east-1 30"
    echo ""
    echo "Optional [days]: 30, 60, or 90 - Find clusters entering extended support within this timeframe"
    exit 1
fi

AGGREGATOR_NAME=$1
REGION=$2
DAYS=${3:-0}

# EKS Version Lifecycle Schedule (End of Standard Support dates)
get_eks_end_date() {
    case "$1" in
        1.23) echo "2024-10-11" ;;
        1.24) echo "2025-01-31" ;;
        1.25) echo "2025-05-01" ;;
        1.26) echo "2025-06-11" ;;
        1.27) echo "2025-07-26" ;;
        1.28) echo "2024-11-26" ;;
        1.29) echo "2025-03-23" ;;
        1.30) echo "2025-07-23" ;;
        1.31) echo "2025-11-26" ;;
        1.32) echo "2026-03-23" ;;
        1.33) echo "2026-07-29" ;;
        1.34) echo "2026-12-02" ;;
       *) echo "" ;;
    esac
}

# RDS MySQL Version Lifecycle Schedule (End of Standard Support dates)
get_mysql_end_date() {
    local version=$1
    local major_minor=$(echo "$version" | grep -oE '^[0-9]+\.[0-9]+')
    case "$major_minor" in
        5.7) echo "2024-02-29" ;;
        8.0) echo "2025-10-31" ;;
        8.4) echo "2028-04-30" ;;
        9.0) echo "2029-04-30" ;;
        *) echo "" ;;
    esac
}

# RDS PostgreSQL Version Lifecycle Schedule (End of Standard Support dates)
get_postgresql_end_date() {
    local version=$1
    local major=$(echo "$version" | grep -oE '^[0-9]+')
    case "$major" in
        11) echo "2024-02-29" ;;
        12) echo "2025-02-28" ;;
        13) echo "2026-02-28" ;;
        14) echo "2027-02-28" ;;
        15) echo "2028-02-29" ;;
        16) echo "2029-02-28" ;;
        17) echo "2030-02-28" ;;
        *) echo "" ;;
    esac
}

# Aurora PostgreSQL Version Lifecycle Schedule (End of Standard Support dates)
get_aurora_postgresql_end_date() {
    local version=$1
    local major=$(echo "$version" | grep -oE '^[0-9]+')
    case "$major" in
        11) echo "2024-02-29" ;;
        12) echo "2025-02-28" ;;
        13) echo "2026-02-28" ;;
        14) echo "2027-02-28" ;;
        15) echo "2028-02-29" ;;
        16) echo "2029-02-28" ;;
        17) echo "2030-02-28" ;;
        *) echo "" ;;
    esac
}

# Calculate target date
if [ $DAYS -gt 0 ]; then
    if [[ "$OSTYPE" == "darwin"* ]]; then
        TARGET_DATE=$(date -v+${DAYS}d +%Y-%m-%d)
    else
        TARGET_DATE=$(date -d "+${DAYS} days" +%Y-%m-%d)
    fi
fi


echo "=========================================="
echo "Extended Support Resources Query"
echo "Aggregator: $AGGREGATOR_NAME"
echo "Region: $REGION"
if [ $DAYS -gt 0 ]; then
    echo "Timeframe: Clusters entering extended support within $DAYS days (by $TARGET_DATE)"
fi
echo "=========================================="

# Function to check if version is approaching extended support
check_version_lifecycle() {
    local version=$1
    local engine=$2
    local end_date=""

    case "$engine" in
        eks)
            local major_minor=$(echo "$version" | grep -oE '^[0-9]+\.[0-9]+')
            end_date=$(get_eks_end_date "$major_minor")
            ;;
        mysql)
            end_date=$(get_mysql_end_date "$version")
            ;;
        postgres*)
            end_date=$(get_postgresql_end_date "$version")
            ;;
        aurora-postgresql)
            end_date=$(get_aurora_postgresql_end_date "$version")
            ;;
    esac

    if [ -z "$end_date" ]; then
        echo "unknown"
        return
    fi

    if [ $DAYS -gt 0 ]; then
        if [[ "$OSTYPE" == "darwin"* ]]; then
            end_epoch=$(date -j -f "%Y-%m-%d" "$end_date" +%s 2>/dev/null || echo 0)
            target_epoch=$(date -j -f "%Y-%m-%d" "$TARGET_DATE" +%s)
            now_epoch=$(date +%s)
        else
            end_epoch=$(date -d "$end_date" +%s 2>/dev/null || echo 0)
            target_epoch=$(date -d "$TARGET_DATE" +%s)
            now_epoch=$(date +%s)
        fi

        if [ $end_epoch -gt $now_epoch ] && [ $end_epoch -le $target_epoch ]; then
            echo "$end_date|match"
        else
            echo "$end_date|nomatch"
        fi
    else
        echo "$end_date|all"
    fi
}

echo ""
if [ $DAYS -gt 0 ]; then
    echo "1. EKS Clusters Entering Extended Support within $DAYS days:"
else
    echo "1. All EKS Clusters"
fi
printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" "ACCOUNT" "REGION" "VERSION" "NAME" "ARN" "EXT_SUPPORT"
echo "------------------------------------------------------------------------------------------------------------------------------------------------------------"

# Query all EKS clusters
CLUSTERS=$(aws configservice select-aggregate-resource-config \
  --region $REGION \
  --configuration-aggregator-name $AGGREGATOR_NAME \
  --expression "SELECT accountId, awsRegion, resourceId, resourceName, configuration.Version WHERE resourceType = 'AWS::EKS::Cluster'" \
  --output json)

# Parse and filter results
echo "$CLUSTERS" | jq -r '.Results[]' | while read -r result; do
    ACCOUNT=$(echo "$result" | jq -r '.accountId // "N/A"')
    AWS_REGION=$(echo "$result" | jq -r '.awsRegion // "N/A"')
    ARN=$(echo "$result" | jq -r '.resourceId // "N/A"')
    NAME=$(echo "$result" | jq -r '.resourceName // "N/A"')
    VERSION=$(echo "$result" | jq -r '.configuration.Version // "N/A"')

    LIFECYCLE_INFO=$(check_version_lifecycle "$VERSION" "eks")
    END_DATE=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f1)
    MATCH=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f2)

    if [ $DAYS -eq 0 ] || [ "$MATCH" = "match" ]; then
        if [[ "$OSTYPE" == "darwin"* ]]; then
            EXT_DATE=$(date -j -v+1d -f "%Y-%m-%d" "$END_DATE" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        else
            EXT_DATE=$(date -d "$END_DATE + 1 day" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        fi
        printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" \
            "$ACCOUNT" "$AWS_REGION" "$VERSION" "$NAME" "$ARN" "$EXT_DATE"
    fi
done | sort -k6



echo ""
if [ $DAYS -gt 0 ]; then
    echo "2. RDS MySQL Instances Entering Extended Support within $DAYS days:"
else
    echo "2. All RDS MySQL Instances:"
fi
printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" "ACCOUNT" "REGION" "VERSION" "NAME" "ARN" "EXT_SUPPORT"
echo "------------------------------------------------------------------------------------------------------------------------------------------------------------"

aws configservice select-aggregate-resource-config \
  --region $REGION \
  --configuration-aggregator-name $AGGREGATOR_NAME \
  --expression "SELECT accountId, awsRegion, resourceId, resourceName, configuration.engine, configuration.engineVersion WHERE (resourceType = 'AWS::RDS::DBCluster' OR resourceType = 'AWS::RDS::DBInstance') AND configuration.engine = 'mysql'" \
  --output json | jq -r '.Results[]' | while read -r result; do
    ACCOUNT=$(echo "$result" | jq -r '.accountId // "N/A"')
    AWS_REGION=$(echo "$result" | jq -r '.awsRegion // "N/A"')
    ARN=$(echo "$result" | jq -r '.resourceId // "N/A"')
    NAME=$(echo "$result" | jq -r '.resourceName // "N/A"')
    VERSION=$(echo "$result" | jq -r '.configuration.engineVersion // "N/A"')

    LIFECYCLE_INFO=$(check_version_lifecycle "$VERSION" "mysql")
    END_DATE=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f1)
    MATCH=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f2)

    if [ $DAYS -eq 0 ] || [ "$MATCH" = "match" ]; then
        if [[ "$OSTYPE" == "darwin"* ]]; then
            EXT_DATE=$(date -j -v+1d -f "%Y-%m-%d" "$END_DATE" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        else
            EXT_DATE=$(date -d "$END_DATE + 1 day" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        fi
        printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" \
            "$ACCOUNT" "$AWS_REGION" "$VERSION" "$NAME" "$ARN" "$EXT_DATE"
    fi
done | sort -k6

echo ""
if [ $DAYS -gt 0 ]; then
    echo "3. RDS PostgreSQL Instances Entering Extended Support within $DAYS days:"
else
    echo "3. All RDS PostgreSQL Instances:"
fi
printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" "ACCOUNT" "REGION" "VERSION" "NAME" "ARN" "EXT_SUPPORT"
echo "------------------------------------------------------------------------------------------------------------------------------------------------------------"

aws configservice select-aggregate-resource-config \
  --region $REGION \
  --configuration-aggregator-name $AGGREGATOR_NAME \
  --expression "SELECT accountId, awsRegion, resourceId, resourceName, configuration.engine, configuration.engineVersion WHERE (resourceType = 'AWS::RDS::DBCluster' OR resourceType = 'AWS::RDS::DBInstance') AND configuration.engine = 'postgres'" \
  --output json | jq -r '.Results[]' | while read -r result; do
    ACCOUNT=$(echo "$result" | jq -r '.accountId // "N/A"')
    AWS_REGION=$(echo "$result" | jq -r '.awsRegion // "N/A"')
    ARN=$(echo "$result" | jq -r '.resourceId // "N/A"')
    NAME=$(echo "$result" | jq -r '.resourceName // "N/A"')
    VERSION=$(echo "$result" | jq -r '.configuration.engineVersion // "N/A"')

    LIFECYCLE_INFO=$(check_version_lifecycle "$VERSION" "postgres")
    END_DATE=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f1)
    MATCH=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f2)

    if [ $DAYS -eq 0 ] || [ "$MATCH" = "match" ]; then
        if [[ "$OSTYPE" == "darwin"* ]]; then
            EXT_DATE=$(date -j -v+1d -f "%Y-%m-%d" "$END_DATE" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        else
            EXT_DATE=$(date -d "$END_DATE + 1 day" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        fi
        printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" \
            "$ACCOUNT" "$AWS_REGION" "$VERSION" "$NAME" "$ARN" "$EXT_DATE"
    fi
done | sort -k6


echo ""
if [ $DAYS -gt 0 ]; then
    echo "4. Aurora PostgreSQL Clusters Entering Extended Support within $DAYS days:"
else
    echo "4. All Aurora PostgreSQL Clusters:"
fi
printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" "ACCOUNT" "REGION" "VERSION" "NAME" "ARN" "EXT_SUPPORT"
echo "------------------------------------------------------------------------------------------------------------------------------------------------------------"

aws configservice select-aggregate-resource-config \
  --region $REGION \
  --configuration-aggregator-name $AGGREGATOR_NAME \
  --expression "SELECT accountId, awsRegion, resourceId, resourceName, configuration.engine, configuration.engineVersion WHERE resourceType = 'AWS::RDS::DBCluster' AND configuration.engine = 'aurora-postgresql'" \
  --output json | jq -r '.Results[]' | while read -r result; do
    ACCOUNT=$(echo "$result" | jq -r '.accountId // "N/A"')
    AWS_REGION=$(echo "$result" | jq -r '.awsRegion // "N/A"')
    ARN=$(echo "$result" | jq -r '.resourceId // "N/A"')
    NAME=$(echo "$result" | jq -r '.resourceName // "N/A"')
    VERSION=$(echo "$result" | jq -r '.configuration.engineVersion // "N/A"')

    LIFECYCLE_INFO=$(check_version_lifecycle "$VERSION" "aurora-postgresql")
    END_DATE=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f1)
    MATCH=$(echo "$LIFECYCLE_INFO" | cut -d'|' -f2)

    if [ $DAYS -eq 0 ] || [ "$MATCH" = "match" ]; then
        if [[ "$OSTYPE" == "darwin"* ]]; then
            EXT_DATE=$(date -j -v+1d -f "%Y-%m-%d" "$END_DATE" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        else
            EXT_DATE=$(date -d "$END_DATE + 1 day" +%Y-%m-%d 2>/dev/null || echo "$END_DATE")
        fi
        printf "%-15s %-15s %-12s %-40s %-60s %-15s\n" \
            "$ACCOUNT" "$AWS_REGION" "$VERSION" "$NAME" "$ARN" "$EXT_DATE"
    fi
done | sort -k6


echo ""
echo "=========================================="
echo "Query completed at $(date)"
echo "=========================================="
