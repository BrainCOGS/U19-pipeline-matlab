classdef TestBehaviorFileMessages < matlab.unittest.TestCase
% Tests that the messages for a behavior file that can't be read don't throw
% an error of their own (an undefined variable, or a struct concatenated into
% text), which replaced the real error (#98, #107, #108).

    methods(Static)
        function code = source(relative_path)
        % Source without full-line comments.
            code = strjoin(TestScheduledTaskScripts.read_lines(relative_path), newline);
            code = regexprep(code, '^\s*%[^\n]*', '', 'lineanchors');
        end
    end

    methods(Test)

        function testUnreadableFileMessagesDoNotThrow(testCase)
            % Their own error replaced the real one (an undefined variable).
            code = TestBehaviorFileMessages.source('schemas/+acquisition/Session.m');
            testCase.verifyEmpty(strfind(code, 'acqsession_file'));
            code = TestBehaviorFileMessages.source('schemas/+lab/+utils/read_behavior_file.m');
            testCase.verifyNotEmpty(regexp(code, ...
                'filepath = data_dir\.new_remote_path_behavior_file;\s*end\s*try', 'once'), ...
                'filepath must be set before the try that prints it');
            % Tables that fetch data_dir as a struct print its path, as
            % concatenating the struct throws.
            for f = {'schemas/+thermal/ThermalSession.m', ...
                     'schemas/generic_manipulation/ManipulationSession.m', ...
                     'schemas/generic_subtask/SubtaskBlock.m', ...
                     'schemas/generic_subtask/SubtaskSession.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsBlock.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsSession.m'}
                code = TestBehaviorFileMessages.source(f{1});
                testCase.verifyNotEmpty(regexp(code, ...
                    'data_dir = fetch\(acquisition\.SessionStarted & key, ''task'', ''new_remote_path_behavior_file''\);', ...
                    'once'), f{1});
                testCase.verifyEmpty(regexp(code, ', data_dir\]', 'once'), ...
                    sprintf('%s concatenates the data_dir struct', f{1}));
            end
        end

        function testThermalSessionReadsItsFile(testCase)
            % fetch1 with two attributes kept only the task.
            code = TestBehaviorFileMessages.source('schemas/+thermal/ThermalSession.m');
            testCase.verifySubstring(code, ['data_dir = fetch(acquisition.SessionStarted & key, ' ...
                '''task'', ''new_remote_path_behavior_file'');']);
            testCase.verifyEmpty(regexp(code, 'fetch1\([^;]*''task'', ''new_remote_path_behavior_file''', 'once'));
        end

        function testReadBehaviorFileWithoutAPathReturnsZero(testCase)
            % A data_dir without new_remote_path_behavior_file: status 0, as
            % for any file that can't be read, not an error.
            key = struct('subject_fullname', 'x', 'session_date', '2026-12-01', 'session_number', 0);
            status = NaN;
            evalc('status = lab.utils.read_behavior_file(key, struct(''task'', ''Towers''));');
            testCase.verifyEqual(status, 0);
        end

        function testChangedFilesParse(testCase)
            files = {'schemas/+acquisition/Session.m', ...
                     'schemas/+lab/+utils/read_behavior_file.m', ...
                     'schemas/+thermal/ThermalSession.m', ...
                     'schemas/generic_manipulation/ManipulationSession.m', ...
                     'schemas/generic_subtask/SubtaskBlock.m', ...
                     'schemas/generic_subtask/SubtaskSession.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsBlock.m', ...
                     'schemas/+behavior_subtask/TwolickspoutsSession.m'};
            for i = 1:numel(files)
                messages = checkcode(fullfile(TestScheduledTaskScripts.repo_root(), files{i}));
                bad = regexp({messages.message}, 'Parse error|unterminated|Invalid', 'once');
                testCase.verifyTrue(all(cellfun(@isempty, bad)), ...
                    sprintf('%s does not parse: %s', files{i}, strjoin({messages.message}, '; ')));
            end
        end

    end
end
