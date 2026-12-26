import 'package:flutter_test/flutter_test.dart';
import 'package:syntrace/features/onboarding/data/onboarding_service.dart';
import 'package:syntrace/features/onboarding/presentation/cubit/onboarding_cubit.dart';
import 'package:syntrace/features/onboarding/presentation/cubit/onboarding_state.dart';

OrganizationOnboarding snapshot({
  int step = 0,
  String revision = 'initial',
  String status = 'notStarted',
  String? industry,
  String? teamSize,
}) => OrganizationOnboarding(
  companyId: 'company-1',
  organizationName: 'SynTrace',
  status: status,
  isFinished: status == 'completed' || status == 'dismissed',
  currentStep: step,
  totalSteps: 5,
  revision: revision,
  industry: industry,
  teamSize: teamSize,
  steps: const {
    'organizationRegistered': true,
    'teamCreated': false,
    'projectCreated': false,
    'jiraConnected': false,
    'githubConnected': false,
  },
);

class FakeOnboardingGateway implements OnboardingGateway {
  FakeOnboardingGateway(this.current);
  OrganizationOnboarding current;
  @override
  bool isCurrent = true;
  int loads = 0, saves = 0, finishes = 0;
  bool conflict = false;
  String? lastRevision, lastStatus;

  @override
  Future<OrganizationOnboarding> load() async {
    loads++;
    return current;
  }

  @override
  Future<OrganizationOnboarding> saveProgress({
    required String revision,
    required int currentStep,
    String? industry,
    String? teamSize,
  }) async {
    saves++;
    lastRevision = revision;
    if (conflict) throw const OnboardingFailure('Conflict', status: 409);
    current = snapshot(
      step: currentStep,
      revision: 'new-revision',
      status: 'inProgress',
      industry: industry,
      teamSize: teamSize,
    );
    return current;
  }

  @override
  Future<OrganizationOnboarding> finish({
    required String revision,
    required String status,
  }) async {
    finishes++;
    lastRevision = revision;
    lastStatus = status;
    if (conflict) throw const OnboardingFailure('Conflict', status: 409);
    current = snapshot(
      step: status == 'completed' ? 4 : current.currentStep,
      revision: 'finished-revision',
      status: status,
    );
    return current;
  }
}

void main() {
  group('Server-side onboarding', () {
    test(
      'loads the server step, organization, and optional readiness',
      () async {
        final gateway = FakeOnboardingGateway(
          snapshot(step: 2, status: 'inProgress', industry: 'Technology'),
        );
        final cubit = OnboardingCubit(gateway: gateway);
        addTearDown(cubit.close);
        await cubit.start();
        final state = cubit.state as OnboardingInProgress;
        expect(state.currentStep, 2);
        expect(state.data.organizationName, 'SynTrace');
        expect(state.data.industry, 'Technology');
        expect(state.readiness['projectCreated'], false);
        cubit.updateOrganizationName('Client-side name');
        expect(
          (cubit.state as OnboardingInProgress).data.organizationName,
          'SynTrace',
        );
      },
    );

    test(
      'step transition sends revision and persists draft on server',
      () async {
        final gateway = FakeOnboardingGateway(
          snapshot(step: 1, revision: 'existing', status: 'inProgress'),
        );
        final cubit = OnboardingCubit(gateway: gateway);
        addTearDown(cubit.close);
        await cubit.start();
        cubit.updateIndustry('Finance');
        cubit.updateTeamSize('11-50');
        await cubit.nextStep();
        expect(gateway.lastRevision, 'existing');
        expect(gateway.saves, 1);
        expect(gateway.current.industry, 'Finance');
        expect(gateway.current.teamSize, '11-50');
        expect((cubit.state as OnboardingInProgress).currentStep, 2);
      },
    );

    test('pending team members remain local and are deduplicated', () async {
      final gateway = FakeOnboardingGateway(snapshot(step: 2));
      final cubit = OnboardingCubit(gateway: gateway);
      addTearDown(cubit.close);
      await cubit.start();
      cubit.addTeamMember({'firstName': 'X', 'email': 'x@x.com'});
      cubit.addTeamMember({'firstName': 'Y', 'email': 'X@x.com'});
      expect((cubit.state as OnboardingInProgress).data.teamMembers.length, 1);
      expect(gateway.saves, 0);
    });

    test('409 reloads instead of retrying a stale progress write', () async {
      final gateway = FakeOnboardingGateway(
        snapshot(step: 1, revision: 'old', status: 'inProgress'),
      );
      final cubit = OnboardingCubit(gateway: gateway);
      addTearDown(cubit.close);
      await cubit.start();
      gateway.current = snapshot(
        step: 3,
        revision: 'latest',
        status: 'inProgress',
      );
      gateway.conflict = true;
      await cubit.nextStep();
      expect(gateway.saves, 1);
      expect(gateway.loads, 2);
      expect((cubit.state as OnboardingInProgress).currentStep, 3);
      gateway.conflict = false;
      await cubit.nextStep();
      expect(gateway.lastRevision, 'latest');
    });

    test('completed and dismissed are terminal backend choices', () async {
      final gateway = FakeOnboardingGateway(
        snapshot(step: 4, revision: 'final', status: 'inProgress'),
      );
      final cubit = OnboardingCubit(gateway: gateway);
      addTearDown(cubit.close);
      await cubit.start();
      await cubit.nextStep();
      expect(gateway.lastStatus, 'completed');
      expect(gateway.lastRevision, 'final');
      expect(cubit.state, isA<OnboardingCompleted>());
      final skipGateway = FakeOnboardingGateway(snapshot());
      final skipCubit = OnboardingCubit(gateway: skipGateway);
      addTearDown(skipCubit.close);
      await skipCubit.start();
      await skipCubit.dismiss();
      expect(skipGateway.lastStatus, 'dismissed');
      expect(skipCubit.state, isA<OnboardingCompleted>());
    });

    test(
      'server already finished goes to completion without any write',
      () async {
        final gateway = FakeOnboardingGateway(
          snapshot(step: 4, status: 'completed'),
        );
        final cubit = OnboardingCubit(gateway: gateway);
        addTearDown(cubit.close);
        await cubit.start();
        expect(cubit.state, isA<OnboardingCompleted>());
        expect(gateway.saves + gateway.finishes, 0);
      },
    );

    test('invalidated access clears draft and blocks writes', () async {
      final gateway = FakeOnboardingGateway(snapshot());
      final cubit = OnboardingCubit(gateway: gateway);
      addTearDown(cubit.close);
      await cubit.start();
      gateway.isCurrent = false;
      cubit.invalidateAccess();
      await cubit.nextStep();
      expect(cubit.state, isA<OnboardingError>());
      expect(gateway.saves, 0);
    });
  });
}
