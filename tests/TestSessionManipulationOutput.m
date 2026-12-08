classdef TestSessionManipulationOutput < matlab.unittest.TestCase
% acquisition.SessionManipulation.ingest_previous_optogenetic_sessions runs in
% every populate_tables, over every session of the last 14 days. Statements
% without a semicolon print on each iteration and flood the night cron log.
%
% Regression context: the night cron log of 2026-12-08 had 482 of these, one per
% session read:
%   ans =
%
%        0     1   482

    methods (Test)
        function no_unsuppressed_output(testCase)
            repo = fileparts(fileparts(mfilename('fullpath')));
            file = fullfile(repo, 'schemas', '+acquisition', 'SessionManipulation.m');
            messages = checkcode(file, '-id');
            printing = messages(strcmp({messages.id}, 'NOPRT'));
            testCase.verifyEmpty(printing, sprintf('Statements that print, at lines %s', ...
                mat2str([printing.line])));
        end
    end
end
