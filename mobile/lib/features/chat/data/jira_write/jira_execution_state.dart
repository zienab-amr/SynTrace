class JiraExecutionState {
  static const stepStates = {
    'pending',
    'claimed',
    'sending',
    'succeeded',
    'rejected',
    'notSent',
    'unknown',
  };

  static const executionStates = {
    'notStarted',
    'inProgress',
    'partiallySucceeded',
    'stopped',
    'requiresReconciliation',
    'succeeded',
  };

  static String aggregate(Iterable<String> states) {
    final values = states.toList();

    if (values.any((state) => !stepStates.contains(state))) {
      throw const FormatException('Unknown execution step state.');
    }

    if (values.isNotEmpty && values.every((state) => state == 'succeeded')) {
      return 'succeeded';
    }

    if (values.contains('unknown')) {
      return 'requiresReconciliation';
    }

    if (values.contains('claimed') || values.contains('sending')) {
      return 'inProgress';
    }

    if (values.contains('rejected') || values.contains('notSent')) {
      return 'stopped';
    }

    if (values.contains('succeeded')) {
      return 'partiallySucceeded';
    }

    return 'notStarted';
  }

  static String label(String state) => switch (state) {
    'pending' => 'Pending',
    'claimed' => 'Claimed',
    'sending' => 'Sending',
    'succeeded' => 'Succeeded',
    'rejected' => 'Rejected',
    'notSent' => 'Not sent',
    'unknown' => 'Outcome unknown',
    'notStarted' => 'Not started',
    'inProgress' => 'In progress',
    'partiallySucceeded' => 'Partially succeeded',
    'stopped' => 'Stopped',
    'requiresReconciliation' => 'Requires reconciliation',
    _ => 'Unavailable',
  };
}
