#!/bin/bash

set -e

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

function check_dependency {
  if ! command -v $1 &> /dev/null
  then
    echo -e "${RED}❌ $1 not installed. Install via: ${NC}$2"
    exit 1
  fi
}

echo -e "${GREEN}🔍 Checking dependencies...${NC}"
check_dependency xcodegen "brew install xcodegen"
check_dependency swiftgen "brew install swiftgen"

echo -e "${GREEN}🚧 Project generation (xcodegen)...${NC}"
xcodegen

echo -e "${GREEN}✨ Resource generation (swiftgen)...${NC}"
swiftgen config run --config swiftgen.yml

workspace=$(find . -maxdepth 1 -name "*.xcodeproj" | head -n 1)

if [[ -n "$workspace" ]]; then
  echo -e "${GREEN}🚀 Opening Xcode workspace: $workspace${NC}"
  open "$workspace"
else
  echo -e "${RED}❗️ .xcodeproj not found.${NC}"
fi

echo -e "${GREEN}✅ Everything is ready!${NC}"
