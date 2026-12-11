classdef TestSessionProtocol < matlab.unittest.TestCase
% acquisition.Session builds session_protocol from the behavioral file's
% log.version.code, log.version.name and log.animal.protocol. No database: the
% lines that build it are read from Session.m and run on synthetic logs.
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
            % Run the session_protocol lines of insertSessionFromFile_Towers on log.
            repo  = fileparts(fileparts(mfilename('fullpath')));
            lines = splitlines(fileread(fullfile(repo, 'schemas', '+acquisition', 'Session.m')));
            first = find(contains(lines, '%Check for log.animal.protocol'), 1);
            last  = find(contains(lines, 'key.session_protocol = session_protocol;'), 1);
            assert(~isempty(first) && ~isempty(last) && first < last, ...
                'TestSessionProtocol:markers', ...
                'The session_protocol lines were not found in Session.m; update the markers in this test');
            body  = strjoin(lines(first:last), newline);
            key   = struct();
            eval(body);
            protocol = key.session_protocol;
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
            % Wiring in Session.m (needs a database to run): errors after the
            % Session insert are warnings, so populate doesn't roll it back.
            repo = fileparts(fileparts(mfilename('fullpath')));
            code = fileread(fullfile(repo, 'schemas', '+acquisition', 'Session.m'));
            insertAt   = strfind(code, 'insert(acquisition.Session, key)');
            tryAt      = strfind(code, 'try');
            followUpAt = strfind(code, 'updateWaterEarnedFromFile(');
            warnAt     = strfind(code, '''acquisition:Session:FollowUpFailed''');
            testCase.verifyNumElements(insertAt, 1);
            testCase.verifyNumElements(warnAt, 1);
            testCase.verifyTrue(any(tryAt > insertAt(1) & tryAt < followUpAt(1)), ...
                'The follow-up records must be inside a try after the Session insert');
            testCase.verifyGreaterThan(warnAt(1), followUpAt(1));
        end

        function name_saved_as_cell(testCase)
            log = TestSessionProtocol.behaviorLog('', @VMR_Visual2Tactile_NLight_AOtest);
            log.version.name = {'vmr_A', 'vmr_B'};
            testCase.verifyEqual(TestSessionProtocol.sessionProtocol(log), ...
                'vmr_tactile2visual_NLight_AOtest.m vmr_A,vmr_B.mat VMR_Visual2Tactile_NLight_AOtest');
        end
    end
end
