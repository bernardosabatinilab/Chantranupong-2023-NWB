function [isValid, output] = validateNWBFile(nwbPath, options)
% validateNWBFile - Validate an NWB file for DANDI compliance using nwbinspector.
%
% Calls the Python-based nwbinspector tool with DANDI configuration.
% DANDI requires that files pass with no CRITICAL-level violations.
%
% Prerequisites:
%   pip install nwbinspector
%
% Usage:
%   validateNWBFile('sub-WT9_ses-01082020_fiberphotometry.nwb')
%   [isValid, output] = validateNWBFile('file.nwb')
%   validateNWBFile('file.nwb', dandiConfig=false)  % basic NWB validation only
%
% Inputs:
%   nwbPath - path to .nwb file (or directory to validate all .nwb files)
%
% Name-value options:
%   dandiConfig - use DANDI-specific validation rules (default: true)
%   verbose     - print full output (default: true)
%
% Outputs:
%   isValid - true if no CRITICAL violations found
%   output  - raw text output from nwbinspector

arguments
    nwbPath char
    options.dandiConfig logical = true
    options.verbose logical = true
end

%% Check nwbinspector is installed
[status, ~] = system('nwbinspector --version');
if status ~= 0
    error(['nwbinspector not found. Install it with:\n' ...
        '  pip install nwbinspector\n' ...
        'Then ensure it is on your system PATH.']);
end

%% Build command
if options.dandiConfig
    cmd = sprintf('nwbinspector "%s" --config dandi 2>&1', nwbPath);
else
    cmd = sprintf('nwbinspector "%s" 2>&1', nwbPath);
end

%% Run validation
fprintf('Running nwbinspector on %s...\n', nwbPath);
if options.dandiConfig
    fprintf('  (using DANDI validation config)\n');
end

[status, output] = system(cmd);

%% Parse results
hasCritical = contains(output, 'CRITICAL', 'IgnoreCase', true);
hasError = contains(output, 'Importance.ERROR') || contains(output, 'ERROR:');
hasWarning = contains(output, 'Importance.WARNING') || contains(output, 'WARNING:');

isValid = ~hasCritical;

%% Display results
if options.verbose
    fprintf('\n--- nwbinspector output ---\n');
    fprintf('%s\n', output);
    fprintf('--- end output ---\n\n');
end

if isValid && ~hasError
    fprintf('PASSED: No critical or error-level issues found.\n');
    if hasWarning
        fprintf('  (Some warnings present - review output above.)\n');
    end
elseif isValid
    fprintf('PASSED (with errors): No CRITICAL issues, but errors found.\n');
    fprintf('  File will upload to DANDI but review errors above.\n');
else
    fprintf('FAILED: CRITICAL issues found. Must be fixed before DANDI upload.\n');
end

end
