# Changelog

All notable changes to Wayhome, called Pi Gateway up to v1.4.0, will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [2.0.0] - 2026-12-24

The project is now Wayhome. There is no upgrade from earlier versions: start from a fresh system.

### Changed
- Setup accepts Debian 13 (trixie) and Raspberry Pi OS based on it, and refuses other systems.
- Setup always installs the firewall.
- Setup takes your SSH public key (`--ssh-key-file`) and the address VPN devices connect to (`--endpoint`).
- Setup leaves password login as it is, for the home network and VPN devices, until `sudo ./scripts/ssh-setup.sh --finalize` ends it.
- Dynamic DNS is DuckDNS only: `setup.sh --duckdns`, with `--duckdns-token-file`.
- The gateway restarts at 04:00 when an update asks for it.

### Added
- `scripts/backup.sh` writes the gateway's keys and settings to one file.
- `setup.sh --dns` sets the DNS server for new VPN devices: cloudflare, google or your own.
- `setup.sh --health-url` requests a URL every 15 minutes while the gateway is well.

### Removed
- Extensions, remote desktop, the interactive command line tool and the quick installer.

### Fixed
- Setup finishes on a fresh Debian 13.
- Removing a VPN device ends its access.

## [1.3.0] - 2025-10-31

### BREAKING CHANGES

**Major Simplification Release** - Pi Gateway refocused on core mission: secure remote access gateway.

#### Removed from Core
- Container orchestration (moved to `extensions/containers/`)
- Web status dashboard (moved to `extensions/dashboard/`)
- Cloud backup integration (moved to `extensions/backup/`)
- Network optimizer (moved to `extensions/network/`)
- Auto-maintenance system (moved to `extensions/maintenance/`)
- Monitoring system (moved to `extensions/monitoring/`)

#### UI Changes
- Removed all emojis and colors from output (plain text only)
- Removed progress bars and ASCII art
- Simplified setup menu (3 choices instead of complex nested menus)
- Reduced setup.sh from 748 to 352 lines (53% reduction)

#### Core Focus
Pi Gateway now focuses exclusively on:
- SSH hardening and secure access
- WireGuard VPN server setup
- Firewall configuration
- System security hardening
- Optional: Remote desktop (VNC) and Dynamic DNS

### Added
- Extensions system for optional advanced features
- Plain text output for better scriptability
- Simplified setup experience
- Extensions documentation

### Changed
- Refocused project scope on secure remote access
- Moved advanced features to optional extensions
- Simplified common.sh (removed colors, emojis)
- Updated README to reflect new mission

### Fixed
- Version inconsistency between VERSION file and common.sh

### Migration Guide

**If you used advanced features:**
1. Advanced features still available in `extensions/` directory
2. Run extension scripts manually: `sudo extensions/containers/container-support.sh`
3. Extensions are standalone and optional

**Core users (SSH + VPN only):**
- No changes needed, setup process is simpler and faster

## [1.2.0] - 2025-09-21

### Added
- **QEMU Pi Emulation Testing Environment** for comprehensive integration testing
- **Enhanced Test Infrastructure** with realistic Pi hardware simulation
- **Improved Code Quality Tools** with optimized shellcheck configuration

### Enhanced
- **Testing Robustness** with better error handling and validation
- **CI/CD Pipeline** with BATS executable permissions and improved reliability
- **Code Organization** with cleaner gitignore patterns and reduced redundancy

### Fixed
- **Version Consistency** across all test files and documentation
- **Development Environment** setup and configuration issues
- **Test Execution** reliability in various environments

### Technical Improvements
- Added QEMU kernel and device tree binaries for Pi emulation
- Enhanced mock system capabilities for comprehensive testing
- Streamlined lint configuration for better code quality enforcement
- Improved test scripts with better permission handling

## [1.1.0] - 2025-09-16

### Added
- **Comprehensive End-to-End Testing Framework** with Docker-based Pi simulation
- **Production Validation Suite** with complete deployment readiness assessment
- **Multiple Testing Environments** (quick, comprehensive, Docker-based)
- **Realistic Pi Hardware Simulation** for safe pre-deployment testing
- **Complete Security Validation** with comprehensive hardening verification
- **CI/CD Improvements** with enhanced testing and quality assurance

### Testing Infrastructure
- **Docker-based Pi Simulation**: Realistic Raspberry Pi OS environment testing
- **E2E Test Suite**: 8 comprehensive test scripts covering all functionality
- **Production Validation**: Complete deployment readiness assessment
- **Security Testing**: Comprehensive validation of all security hardening
- **Service Testing**: All major components (SSH, VPN, firewall) validated
- **Error Handling Validation**: Robust error scenarios tested

### Quality Improvements
- **100% Unit Test Pass Rate**: All 40 BATS tests passing consistently
- **Enhanced CI Pipeline**: Fixed shellcheck, security scanning, and test issues
- **Code Quality**: Resolved all linting warnings and formatting issues
- **Documentation**: Complete E2E testing documentation and validation results

### Technical Enhancements
- **Mock System Improvements**: Enhanced hardware and system simulation
- **Test Automation**: Automated testing workflows for continuous validation
- **Performance Validation**: Installation time and resource usage verified
- **Reliability Testing**: Error handling and recovery procedures validated

### Validation Results
- ✅ **Production Approved**: Comprehensive E2E testing confirms deployment readiness
- ✅ **Security Verified**: All security hardening measures validated
- ✅ **All Components Tested**: SSH, VPN, firewall, monitoring all functional
- ✅ **User Experience Validated**: Setup process confirmed user-friendly
- ✅ **Error Handling Robust**: Comprehensive error scenarios handled gracefully

## [1.0.0] - 2024-09-16

### Added
- **Complete homelab automation system** with security hardening, VPN setup, and monitoring
- **One-command installation** with `curl | bash` support
- **Interactive and non-interactive setup modes** for different user preferences
- **Comprehensive pre-flight validation** with 15+ system checks
- **Real-time progress indicators** with time estimation and visual feedback
- **WireGuard VPN server** with automated client management and QR codes
- **Advanced SSH hardening** with key-based authentication and security defaults
- **System security hardening** with kernel parameters and network protection
- **Advanced firewall configuration** with UFW and fail2ban integration
- **Remote desktop access** via VNC with secure configuration
- **Dynamic DNS support** for reliable external access
- **Comprehensive monitoring system** with web dashboard and health checks
- **Automated maintenance** with system updates and security patches
- **Container platform support** for Docker and self-hosted services
- **Backup and recovery system** with multiple storage backends
- **Cloud backup integration** with encryption and automated retention
- **Network optimization** with performance tuning and QoS
- **Status dashboard** with real-time system metrics and service monitoring
- **40+ unit tests** with 100% pass rate and comprehensive coverage
- **Cross-platform testing** with Docker, QEMU, and hardware mocking
- **Production-ready documentation** with beginner-friendly guides
- **Troubleshooting guides** with solutions for common issues
- **Extension system** for custom services and third-party integrations

### Changed
- **Unified logging system** across all components
- **Standardized error handling** with consistent exit codes
- **Improved configuration management** with centralized settings
- **Enhanced security defaults** following industry best practices

### Technical Improvements
- **Infrastructure as Code** principles with version-controlled configurations
- **Comprehensive test coverage** with unit, integration, and end-to-end tests
- **CI/CD pipeline** with automated testing and quality checks
- **Code quality standards** with shellcheck validation and formatting
- **Modular architecture** with reusable components and clean interfaces

### Documentation
- **Complete setup guides** for different skill levels
- **Comprehensive API documentation** for programmatic access
- **Security best practices** guide with hardening recommendations
- **Extension development guide** for creating custom services
- **Troubleshooting documentation** with common solutions

### Security Features
- **Defense-in-depth architecture** with multiple security layers
- **Automated vulnerability scanning** and security updates
- **Intrusion detection and prevention** with real-time monitoring
- **Secure defaults** for all services and configurations
- **Regular security audits** with compliance reporting

## [0.9.0] - Development Phase
- Initial development and testing
- Core functionality implementation
- Security hardening development
- Testing infrastructure setup

## [0.1.0] - Project Inception
- Project planning and architecture design
- Repository structure and initial codebase
- Development environment setup