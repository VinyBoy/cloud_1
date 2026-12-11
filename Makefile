
.DEFAULT_GOAL := help

# Local environment
PYTHON          ?= python3
VENV            := .venv
VENV_READY      := $(VENV)/.installed
REQUIREMENTS    := requirements.txt

# Ansible executables
ANSIBLE         := $(VENV)/bin/ansible
ANSIBLE_PLAYBOOK := $(VENV)/bin/ansible-playbook
ANSIBLE_INVENTORY := $(VENV)/bin/ansible-inventory

# Ansible configuration
INVENTORY       ?= ansible/inventory.ini
PLAYBOOK        ?= ansible/playbook.yml
HOST            ?= cloud

VAULT_ARGS      ?= --ask-vault-pass
SSH_ARGS        ?=

# Direct SSH maintenance
VPS             ?= root@51.159.142.102
PROJECT_DIR     ?= /opt/cloud-1
SSH_OPTIONS     ?=

.PHONY: help setup ping deploy deploy-vault syntax inventory \
        ssh ps logs restart clean-local

help:
	@echo "Cloud-1 - Available commands:"
	@echo ""
	@echo "  make setup        Install local dependencies"
	@echo "  make ping         Test Ansible connection"
	@echo "  make deploy       Deploy the infrastructure"
	@echo "  make syntax       Check playbook syntax"
	@echo "  make inventory    Show inventory graph"
	@echo "  make ssh          Connect to the VPS"
	@echo "  make ps           Show running containers"
	@echo "  make logs         Show container logs"
	@echo "  make restart      Restart the stack"
	@echo "  make clean-local  Remove local virtualenv"

# Local bootstrap

setup: $(VENV_READY)

$(VENV_READY): $(REQUIREMENTS)
	$(PYTHON) -m venv "$(VENV)"
	$(VENV)/bin/python -m pip install -r "$(REQUIREMENTS)"
	touch "$@"

# Ansible

ping: setup
	$(ANSIBLE) -i "$(INVENTORY)" $(HOST) -m ping \
		$(SSH_ARGS) $(VAULT_ARGS)

deploy: setup
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" "$(PLAYBOOK)" \
		--limit "$(HOST)" $(SSH_ARGS) $(VAULT_ARGS)

deploy-vault: deploy

syntax: setup
	$(ANSIBLE_PLAYBOOK) -i "$(INVENTORY)" "$(PLAYBOOK)" \
		--syntax-check $(VAULT_ARGS)

inventory: setup
	$(ANSIBLE_INVENTORY) -i "$(INVENTORY)" \
		--graph $(VAULT_ARGS)

# Remote maintenance

ssh:
	ssh $(SSH_OPTIONS) "$(VPS)"

ps:
	ssh $(SSH_OPTIONS) "$(VPS)" \
		"cd $(PROJECT_DIR) && docker compose ps"

logs:
	ssh $(SSH_OPTIONS) "$(VPS)" \
		"cd $(PROJECT_DIR) && docker compose logs --tail=100"

restart:
	ssh $(SSH_OPTIONS) "$(VPS)" \
		"cd $(PROJECT_DIR) && docker compose restart"

# Local cleanup

clean-local:
	rm -rf "$(VENV)"
