import 'dart:convert';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:syntrace/core/theme/theme_controller.dart';
import 'package:syntrace/features/employees/data/employees_repository.dart';
import 'package:syntrace/features/onboarding/data/onboarding_data.dart';
import 'package:syntrace/features/onboarding/data/onboarding_service.dart';
import 'package:syntrace/features/role/data/roles_repository.dart';

import 'onboarding_state.dart';

class OnboardingCubit extends Cubit<OnboardingState> {
  OnboardingCubit({
    EmployeesRepository? employeesRepository,
    OnboardingGateway? gateway,
  }) : _employeesRepository = employeesRepository ?? EmployeesRepository(),
       _gateway = gateway ?? OnboardingService(),
       super(const OnboardingInitial());

  final EmployeesRepository _employeesRepository;
  final OnboardingGateway _gateway;
  OrganizationOnboarding? _server;
  bool _isSubmitting = false;
  int _operation = 0;

  OnboardingInProgress? get _currentState =>
      state is OnboardingInProgress ? state as OnboardingInProgress : null;

  bool _current(int operation) =>
      !isClosed && operation == _operation && _gateway.isCurrent;

  void invalidateAccess() {
    if (isClosed) return;
    _operation++;
    _isSubmitting = false;
    _server = null;
    emit(
      const OnboardingError(
        'Workspace setup access changed. Reload to continue.',
      ),
    );
  }

  void _publish(OrganizationOnboarding snapshot, {OnboardingData? local}) {
    _server = snapshot;
    final data =
        (local ??
                OnboardingData(
                  isDarkMode: ThemeController.themeMode.value == ThemeMode.dark,
                ))
            .copyWith(
              organizationName: snapshot.organizationName,
              industry: snapshot.industry ?? '',
              customIndustry: '',
              teamSize: snapshot.teamSize ?? '',
            );
    if (snapshot.isFinished) {
      emit(OnboardingCompleted(data.copyWith(teamMembers: const [])));
    } else {
      emit(
        OnboardingInProgress(
          currentStep: snapshot.currentStep,
          data: data,
          readiness: snapshot.steps,
          canGoNext: true,
        ),
      );
    }
  }

  Future<void> start() async {
    if (_isSubmitting || isClosed) return;
    final operation = ++_operation;
    _isSubmitting = true;
    _server = null;
    emit(const OnboardingLoading());
    try {
      final snapshot = await _gateway.load();
      if (_current(operation)) {
        _publish(snapshot);
      } else if (!isClosed && operation == _operation) {
        invalidateAccess();
      }
    } catch (error) {
      assert(() {
        debugPrint('[Onboarding] Exception: ${error.runtimeType}');
        return true;
      }());
      if (!isClosed && operation == _operation) {
        emit(OnboardingError(_message(error)));
      }
    } finally {
      if (operation == _operation) _isSubmitting = false;
    }
  }

  String _message(Object error) => error is OnboardingFailure
      ? error.displayMessage
      : 'Unable to confirm workspace setup. Reload and try again.';

  Future<void> nextStep() async {
    final current = _currentState;
    if (current == null || _isSubmitting || !current.canGoNext) return;
    if (current.isLastStep) {
      await _finish(current, 'completed');
    } else {
      await _saveStep(current, current.currentStep + 1);
    }
  }

  Future<void> previousStep() async {
    final current = _currentState;
    if (current == null || current.isFirstStep || _isSubmitting) return;
    await _saveStep(current, current.currentStep - 1);
  }

  Future<void> goToStep(int step) async {
    final current = _currentState;
    if (current == null ||
        _isSubmitting ||
        step < 0 ||
        step >= OnboardingInProgress.totalSteps) {
      return;
    }
    // A queued employee must be created or removed before leaving the team step.
    if (current.data.teamMembers.isNotEmpty && step != current.currentStep) {
      return;
    }
    await _saveStep(current, step);
  }

  Future<void> dismiss() async {
    final current = _currentState;
    if (current == null || _isSubmitting) return;
    await _finish(current, 'dismissed');
  }

  Future<void> _saveStep(OnboardingInProgress current, int next) async {
    final draft = _server;
    if (draft == null || !_gateway.isCurrent) {
      invalidateAccess();
      return;
    }
    final operation = ++_operation;
    _isSubmitting = true;
    emit(const OnboardingLoading());
    var local = current.data;
    try {
      // Employee creation is a separate authorized operation, never part of
      // the onboarding progress/status payload. Do not store credentials.
      if (current.currentStep == 2 &&
          next > 2 &&
          local.teamMembers.isNotEmpty) {
        final latest = await _gateway.load();
        if (!_current(operation)) return;
        if (latest.revision != draft.revision || latest.isFinished) {
          emit(
            const OnboardingError(
              'Workspace setup changed. Review the refreshed state.',
            ),
          );
          _publish(latest, local: local);
          return;
        }
        final roles = await RolesRepository().getAllRoles();
        if (!_current(operation)) return;
        if (!roles.success || roles.data == null) {
          throw const OnboardingFailure('Unable to verify workspace roles.');
        }
        while (local.teamMembers.isNotEmpty) {
          if (!_current(operation)) return;
          final member = local.teamMembers.first;
          final rawIds = member['roleIds'];
          final decoded = rawIds == null
              ? const <String>[]
              : jsonDecode(rawIds);
          final selected =
              decoded is List && decoded.every((id) => id is String)
              ? decoded.cast<String>().toSet()
              : <String>{};
          final available = roles.data!.map((role) => role.id).toSet();
          if (selected.isEmpty || !available.containsAll(selected)) {
            throw OnboardingFailure(
              'Select valid workspace roles for ${member['email']}.',
            );
          }
          final result = await _employeesRepository.createEmployee(
            firstName: member['firstName'] ?? '',
            lastName: member['lastName'] ?? '',
            email: member['email'] ?? '',
            password: member['password'] ?? '',
            phoneNumber: member['phoneNumber'] ?? '',
            roleIds: selected,
          );
          if (!_current(operation)) return;
          if (!result.success || result.data != true) {
            throw const OnboardingFailure(
              'Employee creation was not confirmed. Check Employees before retrying.',
            );
          }
          local = local.copyWith(
            teamMembers: local.teamMembers.skip(1).toList(),
          );
        }
      }
      final updated = await _gateway.saveProgress(
        revision: draft.revision,
        currentStep: next,
        industry:
            (local.industry == 'Other' && local.customIndustry.trim().isNotEmpty
                    ? local.customIndustry
                    : local.industry)
                .trim(),
        teamSize: local.teamSize.trim(),
      );
      if (_current(operation)) _publish(updated, local: local);
    } catch (error) {
      assert(() {
        debugPrint('[Onboarding] Exception: ${error.runtimeType}');
        return true;
      }());
      if (_current(operation)) {
        await _recover(error, current.copyWith(data: local), operation);
      }
    } finally {
      if (operation == _operation) {
        _isSubmitting = false;
        if (!isClosed && !_gateway.isCurrent) invalidateAccess();
      }
    }
  }

  Future<void> _finish(OnboardingInProgress current, String status) async {
    final draft = _server;
    if (draft == null || !_gateway.isCurrent) {
      invalidateAccess();
      return;
    }
    if (status == 'completed' && current.data.teamMembers.isNotEmpty) {
      emit(
        const OnboardingError(
          'Go back to the team step and review pending members before completing setup.',
        ),
      );
      emit(current);
      return;
    }
    final operation = ++_operation;
    _isSubmitting = true;
    emit(const OnboardingLoading());
    try {
      final result = await _gateway.finish(
        revision: draft.revision,
        status: status,
      );
      if (!_current(operation)) return;
      if (!result.isFinished) {
        throw const OnboardingFailure('Setup completion was not confirmed.');
      }
      _publish(result, local: current.data.copyWith(teamMembers: const []));
    } catch (error) {
      assert(() {
        debugPrint('[Onboarding] Exception: ${error.runtimeType}');
        return true;
      }());
      if (_current(operation)) await _recover(error, current, operation);
    } finally {
      if (operation == _operation) {
        _isSubmitting = false;
        if (!isClosed && !_gateway.isCurrent) invalidateAccess();
      }
    }
  }

  Future<void> _recover(
    Object error,
    OnboardingInProgress previous,
    int operation,
  ) async {
    // A conflict or uncertain transport result must never replay a mutation.
    // Refresh the authoritative state first, then require a new user action.
    final uncertain =
        error is! OnboardingFailure ||
        error.status == null ||
        error.status == 409 ||
        error.status == 401 ||
        (error.status ?? 0) >= 500;
    if (!uncertain) {
      emit(OnboardingError(_message(error)));
      emit(previous);
      return;
    }
    try {
      final latest = await _gateway.load();
      if (!_current(operation)) return;
      emit(
        OnboardingError(
          error is OnboardingFailure && error.status == 409
              ? 'Workspace setup changed. Review the refreshed state before trying again.'
              : _message(error),
        ),
      );
      _publish(latest, local: previous.data);
    } catch (_) {
      if (!isClosed && operation == _operation) {
        _server = null;
        emit(
          const OnboardingError(
            'Unable to refresh workspace setup. Reload before making changes.',
          ),
        );
      }
    }
  }

  void updateOrganizationName(String name) {
    // Organization identity is read-only; only the server supplies its name.
  }

  void updateIndustry(String industry) {
    final current = _currentState;
    if (current == null) return;
    _updateData(
      current.data.copyWith(
        industry: industry,
        customIndustry: industry == 'Other' ? current.data.customIndustry : '',
      ),
    );
  }

  void updateCustomIndustry(String value) {
    final current = _currentState;
    if (current == null) return;
    _updateData(current.data.copyWith(customIndustry: value));
  }

  void updateTeamSize(String size) {
    final current = _currentState;
    if (current == null) return;
    _updateData(current.data.copyWith(teamSize: size));
  }

  void addTeamMember(Map<String, String> member) {
    final current = _currentState;
    if (current == null || _isSubmitting) return;
    final email = (member['email'] ?? '').trim().toLowerCase();
    if (email.isEmpty ||
        current.data.teamMembers.any(
          (item) => item['email']?.trim().toLowerCase() == email,
        )) {
      return;
    }
    _updateData(
      current.data.copyWith(
        teamMembers: [
          ...current.data.teamMembers,
          {...member, 'email': email},
        ],
      ),
    );
  }

  void removeTeamMember(String email) {
    final current = _currentState;
    if (current == null || _isSubmitting) return;
    _updateData(
      current.data.copyWith(
        teamMembers: current.data.teamMembers
            .where(
              (member) =>
                  member['email']?.trim().toLowerCase() !=
                  email.trim().toLowerCase(),
            )
            .toList(),
      ),
    );
  }

  void updateDarkMode(bool value) {
    final current = _currentState;
    if (current == null || _isSubmitting) return;
    ThemeController.setTheme(value ? ThemeMode.dark : ThemeMode.light);
    _updateData(current.data.copyWith(isDarkMode: value));
  }

  // Notification preferences are managed by the notification feature.
  void updateNotifications(bool value) {}

  void _updateData(OnboardingData data) {
    final current = _currentState;
    if (current == null || _isSubmitting || isClosed || !_gateway.isCurrent) {
      return;
    }
    emit(current.copyWith(data: data, canGoNext: true));
  }
}
