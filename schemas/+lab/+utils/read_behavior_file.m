function [status,data] = read_behavior_file(key, data_dir, only_log)
%read_behavior_file, read information from behavioral file
% Inputs
% key      = Session key (must be only one session)
% data_dir = Not used, directory where behavior file is located, leave empty
% only_log = load only the log variable, whatever the task (default false:
%            only Towers files are loaded that way)
% Outputs
% status   = 1 if read was successfull 0 otherwise
% data     = beahvior file data structure 



data = [];
status = 0;

%Get data directory
if nargin < 3
    only_log = false;
end
% [] (not an empty fetch result) means "look it up", so only_log can be passed.
if nargin < 2 || (isnumeric(data_dir) && isempty(data_dir))
    data_dir = fetch(acquisition.SessionStarted & key, 'task', 'new_remote_path_behavior_file');
end

%Check if key references too many or too few sessions.
if length(data_dir) > 1
   warning('Multiple behavior files from given key');
   return
end

if isempty(data_dir)
   warning('No session found from given key'); 
   return
end

%Load behavioral file
% Set before the try so the message below works when the path can't be
% resolved. A data_dir that isn't SessionStarted's struct (e.g. a bare path)
% fails inside the try, so the caller gets status 0 rather than an error.
filepath = '(path unknown)';
if isstruct(data_dir) && isfield(data_dir, 'new_remote_path_behavior_file')
    filepath = data_dir.new_remote_path_behavior_file;
end
try
    % Get final path for this specific system
    [~, filepath] = lab.utils.get_path_from_official_dir(data_dir.new_remote_path_behavior_file);
    % All towers task behavior files have a log variable
    if only_log || data_dir.task == "Towers"
        data = load(filepath,'log');
        status = 1;
    else
        data = load(filepath);
        status = 1;
    end
catch
    disp(['Could not open behavioral file: ', filepath])
end

end

