#!/bin/bash

# ============================================
# MLOps Automation Script
# AWS ECR + Lambda + API Gateway
# ============================================

set -e  # Exit on error

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}🚀 MLOps Pipeline Automation Starting${NC}"
echo -e "${GREEN}========================================${NC}"

# Configuration
AWS_REGION="us-east-1"
ECR_REPO_NAME="mlops-sentiment-api"
LAMBDA_FUNCTION_NAME="mlops-sentiment-function"
API_NAME="mlops-sentiment-api"

# Get AWS Account ID
AWS_ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
echo -e "${GREEN}✅ AWS Account ID: ${AWS_ACCOUNT_ID}${NC}"

# ============================================
# PHASE 1: Create ECR Repository
# ============================================
echo -e "\n${YELLOW}📦 Step 1: Creating ECR Repository...${NC}"

# Check if repository exists
if aws ecr describe-repositories --repository-names ${ECR_REPO_NAME} --region ${AWS_REGION} 2>/dev/null; then
    echo -e "${YELLOW}⚠️  Repository already exists, using existing...${NC}"
else
    aws ecr create-repository \
        --repository-name ${ECR_REPO_NAME} \
        --region ${AWS_REGION} \
        --image-scanning-configuration scanOnPush=true
    echo -e "${GREEN}✅ ECR Repository created${NC}"
fi

ECR_URI="${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com/${ECR_REPO_NAME}"

# ============================================
# PHASE 2: Build and Push Docker Image
# ============================================
echo -e "\n${YELLOW}🐳 Step 2: Building Docker Image...${NC}"

# Login to ECR
aws ecr get-login-password --region ${AWS_REGION} | docker login --username AWS --password-stdin ${AWS_ACCOUNT_ID}.dkr.ecr.${AWS_REGION}.amazonaws.com

# Build the image
docker build -t ${ECR_REPO_NAME}:latest .

# Tag the image
docker tag ${ECR_REPO_NAME}:latest ${ECR_URI}:latest

# Push the image
echo -e "${YELLOW}📤 Pushing image to ECR...${NC}"
docker push ${ECR_URI}:latest
echo -e "${GREEN}✅ Image pushed to ECR${NC}"

# ============================================
# PHASE 3: Create IAM Role for Lambda
# ============================================
echo -e "\n${YELLOW}🔐 Step 3: Creating IAM Role for Lambda...${NC}"

ROLE_NAME="lambda-ecr-execution-role"
TRUST_POLICY='{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": {"Service": "lambda.amazonaws.com"},
    "Action": "sts:AssumeRole"
  }]
}'

# Create role if it doesn't exist
if aws iam get-role --role-name ${ROLE_NAME} 2>/dev/null; then
    echo -e "${YELLOW}⚠️  Role already exists${NC}"
else
    echo "$TRUST_POLICY" > /tmp/trust-policy.json
    aws iam create-role \
        --role-name ${ROLE_NAME} \
        --assume-role-policy-document file:///tmp/trust-policy.json
fi

# Attach policies
aws iam attach-role-policy \
    --role-name ${ROLE_NAME} \
    --policy-arn arn:aws:iam::aws:policy/service-role/AWSLambdaBasicExecutionRole

aws iam attach-role-policy \
    --role-name ${ROLE_NAME} \
    --policy-arn arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly

echo -e "${GREEN}✅ IAM Role configured${NC}"

# ============================================
# PHASE 4: Create Lambda Function
# ============================================
echo -e "\n${YELLOW}⚡ Step 4: Creating Lambda Function...${NC}"

# Wait for role to propagate
sleep 5

# Delete existing function if exists
aws lambda delete-function --function-name ${LAMBDA_FUNCTION_NAME} --region ${AWS_REGION} 2>/dev/null || true

# Create Lambda function
aws lambda create-function \
    --function-name ${LAMBDA_FUNCTION_NAME} \
    --package-type Image \
    --code ImageUri=${ECR_URI}:latest \
    --role arn:aws:iam::${AWS_ACCOUNT_ID}:role/${ROLE_NAME} \
    --region ${AWS_REGION} \
    --timeout 30 \
    --memory-size 512

echo -e "${GREEN}✅ Lambda function created${NC}"

# Wait for function to be ready
sleep 10

# ============================================
# PHASE 5: Create API Gateway
# ============================================
echo -e "\n${YELLOW}🌐 Step 5: Creating API Gateway...${NC}"

# Create REST API
API_ID=$(aws apigateway create-rest-api \
    --name ${API_NAME} \
    --region ${AWS_REGION} \
    --query 'id' \
    --output text)

echo -e "${GREEN}✅ API created with ID: ${API_ID}${NC}"

# Get root resource ID
ROOT_ID=$(aws apigateway get-resources \
    --rest-api-id ${API_ID} \
    --region ${AWS_REGION} \
    --query 'items[0].id' \
    --output text)

# Create proxy resource
PROXY_ID=$(aws apigateway create-resource \
    --rest-api-id ${API_ID} \
    --region ${AWS_REGION} \
    --parent-id ${ROOT_ID} \
    --path-part "{proxy+}" \
    --query 'id' \
    --output text)

# Create ANY method on proxy
aws apigateway put-method \
    --rest-api-id ${API_ID} \
    --region ${AWS_REGION} \
    --resource-id ${PROXY_ID} \
    --http-method ANY \
    --authorization-type NONE

# Set up integration
aws apigateway put-integration \
    --rest-api-id ${API_ID} \
    --region ${AWS_REGION} \
    --resource-id ${PROXY_ID} \
    --http-method ANY \
    --type AWS_PROXY \
    --integration-http-method POST \
    --uri arn:aws:apigateway:${AWS_REGION}:lambda:path/2015-03-31/functions/arn:aws:lambda:${AWS_REGION}:${AWS_ACCOUNT_ID}:function:${LAMBDA_FUNCTION_NAME}/invocations

# Create root method
aws apigateway put-method \
    --rest-api-id ${API_ID} \
    --region ${AWS_REGION} \
    --resource-id ${ROOT_ID} \
    --http-method ANY \
    --authorization-type NONE

# Set up root integration
aws apigateway put-integration \
    --rest-api-id ${API_ID} \
    --region ${AWS_REGION} \
    --resource-id ${ROOT_ID} \
    --http-method ANY \
    --type AWS_PROXY \
    --integration-http-method POST \
    --uri arn:aws:apigateway:${AWS_REGION}:lambda:path/2015-03-31/functions/arn:aws:lambda:${AWS_REGION}:${AWS_ACCOUNT_ID}:function:${LAMBDA_FUNCTION_NAME}/invocations

# Deploy API
aws apigateway create-deployment \
    --rest-api-id ${API_ID} \
    --region ${AWS_REGION} \
    --stage-name prod

API_URL="https://${API_ID}.execute-api.${AWS_REGION}.amazonaws.com/prod"

# ============================================
# PHASE 6: Add Lambda Permission for API Gateway
# ============================================
echo -e "\n${YELLOW}🔓 Step 6: Adding Lambda permissions...${NC}"

aws lambda add-permission \
    --function-name ${LAMBDA_FUNCTION_NAME} \
    --statement-id api-gateway-invoke \
    --action lambda:InvokeFunction \
    --principal apigateway.amazonaws.com \
    --source-arn "arn:aws:execute-api:${AWS_REGION}:${AWS_ACCOUNT_ID}:${API_ID}/*/*" \
    --region ${AWS_REGION} 2>/dev/null || true

# ============================================
# SUMMARY
# ============================================
echo -e "\n${GREEN}========================================${NC}"
echo -e "${GREEN}✅ SETUP COMPLETE!${NC}"
echo -e "${GREEN}========================================${NC}"
echo -e "${GREEN}🌍 API URL: ${API_URL}${NC}"
echo -e "${GREEN}📖 Interactive Docs: ${API_URL}/docs${NC}"
echo -e "${GREEN}🏥 Health Check: ${API_URL}/health${NC}"
echo -e "\n${YELLOW}Test your API:${NC}"
echo "curl -X POST ${API_URL}/predict -H 'Content-Type: application/json' -d '{\"text\":\"I love this amazing API!\"}'"
echo -e "\n${GREEN}========================================${NC}"

# Save URL for reference
echo ${API_URL} > /tmp/api_url.txt
