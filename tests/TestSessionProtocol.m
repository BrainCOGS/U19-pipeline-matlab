classdef TestSessionProtocol < matlab.unittest.TestCase
% acquisition.Session builds session_protocol from the behavioral file's
% log.version.code, log.version.name and log.animal.protocol, with
% lab.utils.session_protocol. No database: it runs on synthetic logs.
%
% Regression context: populate_tables printed, for three test-user sessions of
% 2026-09-24 (e.g. testuser_1234_vmr2),
%   The following error occurred converting from char to function_handle:
%   Too many output arguments.
%   'Error in here: .../schemas/+acquisition/Session.m, Session.insertSessionFromFile_Towers, 99'
% In those files log.version.name is a function handle (@vmr_tactile2visual_NLight_AOtest)
% instead of the usual char, so concatenating it with chars failed.

    methods (Static)
        function protocol = sessionProtocol(log)
            protocol = lab.utils.session_protocol(log);
        end

        function log = behaviorLog(name, protocol)
            log.version = struct('code', @vmr_tactile2visual_NLight_AOtest, 'name', name);
            log.animal  = struct('protocol', protocol);
        end
    end

    methods (Test)
        function name_saved_as_function_handle(testCase)
            log = TestSessionProtocol.behaviorLog(@vmr_tactile2visual_NLight_AOtest, @VMR_Visual2Tactile_NLight_AOtest);
            testCase.verifyEqual(TestSessionProtocol.sessionProtocol(log), ...
                'vmr_tactile2visual_NLight_AOtest.m vmr_tactile2visual_NLight_AOtest.mat VMR_Visual2Tactile_NLight_AOtest');
        end

        function name_saved_as_char(testCase)
            % The usual case; the stored string must not change.
            log = TestSessionProtocol.behaviorLog('vmr_Tactile2Visual_NLight_AOTest2', @VMR_Visual2Tactile_NLight_AOtest);
            testCase.verifyEqual(TestSessionProtocol.sessionProtocol(log), ...
                'vmr_tactile2visual_NLight_AOtest.m vmr_Tactile2Visual_NLight_AOTest2.mat VMR_Visual2Tactile_NLight_AOtest');
        end

        function name_saved_as_string(testCase)
            log = TestSessionProtocol.behaviorLog("vmr_Tactile2Visual_NLight", @VMR_Visual2Tactile_NLight_AOtest);
            testCase.verifyEqual(TestSessionProtocol.sessionProtocol(log), ...
                'vmr_tactile2visual_NLight_AOtest.m vmr_Tactile2Visual_NLight.mat VMR_Visual2Tactile_NLight_AOtest');
        end

        function no_animal_protocol(testCase)
            log = TestSessionProtocol.behaviorLog('vmr_Tactile2Visual_NLight', []);
            log.animal = rmfield(log.animal, 'protocol');
            testCase.verifyEqual(TestSessionProtocol.sessionProtocol(log), ...
                'vmr_tactile2visual_NLight_AOtest.m vmr_Tactile2Visual_NLight.mat ');

            log.animal = [];
            testCase.verifyEqual(TestSessionProtocol.sessionProtocol(log), ...
                'vmr_tactile2visual_NLight_AOtest.m vmr_Tactile2Visual_NLight.mat ');
        end

        function text_conversion(testCase)
            testCase.verifyEqual(lab.utils.log_value_text('abc'), 'abc');
            testCase.verifyEqual(lab.utils.log_value_text("abc"), 'abc');
            testCase.verifyEqual(lab.utils.log_value_text(@max), 'max');
            testCase.verifyEqual(lab.utils.log_value_text([]), '');
            testCase.verifyEqual(lab.utils.log_value_text(''), '');
        end

        function other_value_types(testCase)
            % Values that aren't names still give one row of text, so the
            % concatenation that builds session_protocol can't fail.
            testCase.verifyEqual(lab.utils.log_value_text({'a', 'bc'}), 'a,bc');
            testCase.verifyEqual(lab.utils.log_value_text(["a", "bc"]), 'a,bc');
            testCase.verifyEqual(lab.utils.log_value_text(['ab'; 'cd']), 'ab,cd');
            testCase.verifyEqual(lab.utils.log_value_text(('abc').'), 'abc');
            testCase.verifyError(@() lab.utils.log_value_text(repmat('a', 2, 2, 2)), ...
                'lab:utils:log_value_text:UnsupportedType');
            testCase.verifyEqual(lab.utils.log_value_text(3), '3');
            testCase.verifyEqual(lab.utils.log_value_text([1 2]), '[1 2]');
            testCase.verifyEqual(lab.utils.log_value_text(true), 'true');
            testCase.verifyError(@() lab.utils.log_value_text(struct('a', 1)), ...
                'lab:utils:log_value_text:UnsupportedType');
        end

        function follow_up_failures_keep_the_session(testCase)
            % Wiring in Session.m (needs a database to run): errors from the
            % follow-up records are warnings, so populate doesn't roll back
            % the Session insert before them.
            code = TestPopulateErrorReporting.source('schemas/+acquisition/Session.m');
            testCase.verifyNotEmpty(regexp(code, ['insert\(acquisition\.Session, key\)\s*' ...
                'try\s*self\.insertFollowUpRecords\(key, log\)\s*' ...
                'catch err\s*warning\(''acquisition:Session:FollowUpFailed'''], 'once'));
            testCase.verifySubstring(code, 'key.session_protocol = lab.utils.session_protocol(log);');
        end

        function name_saved_as_cell(testCase)
            log = TestSessionProtocol.behaviorLog('', @VMR_Visual2Tactile_NLight_AOtest);
            log.version.name = {'vmr_A', 'vmr_B'};
            testCase.verifyEqual(TestSessionProtocol.sessionProtocol(log), ...
                'vmr_tactile2visual_NLight_AOtest.m vmr_A,vmr_B.mat VMR_Visual2Tactile_NLight_AOtest');
        end
    end
end
