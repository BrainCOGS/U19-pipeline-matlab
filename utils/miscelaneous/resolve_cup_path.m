function [path, problem] = resolve_cup_path(remote_path)
% RESOLVE_CUP_PATH This machine's path to a file on cup, from the path stored
% in the database (e.g. new_remote_path_behavior_file).
%
%   [path, problem] = resolve_cup_path(remote_path)
%
%   problem is '' when the path was resolved. Otherwise path is '' and
%   problem says why: lab.utils.get_path_from_official_dir returned nothing,
%   or threw (caught, so one bad path doesn't stop a loop over sessions).

    path = '';
    problem = '';
    try
        [~, path] = lab.utils.get_path_from_official_dir(remote_path);
        if isempty(path)
            problem = 'cup path not resolved';
        end
    catch err
        path = '';
        problem = sprintf('cup path not resolved: %s', err.message);
    end
end
