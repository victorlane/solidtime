<?php

declare(strict_types=1);

namespace App\Http\Requests\V1;

use App\Models\Organization;
use App\Models\Task;
use Illuminate\Database\Eloquent\Builder;
use Illuminate\Foundation\Http\FormRequest;
use Illuminate\Support\Str;
use Illuminate\Validation\ConditionalRules;
use Illuminate\Validation\Rule;
use Korridor\LaravelModelValidationRules\Rules\ExistsEloquent;

class BaseFormRequest extends FormRequest
{
    /**
     * @return list<string>
     */
    protected function moneyRules(bool $bigInt = false): array
    {
        $rules = [
            'integer',
            'min:0',
        ];
        if ($bigInt) {
            $rules[] = 'max:9223372036854775807';
        } else {
            $rules[] = 'max:2147483647';
        }

        return $rules;
    }

    /**
     * Validation rules for a metadata object (string keys, string values, f.e. for references to external systems).
     *
     * @param  string  $prefix  Path the metadata object lives under, f.e. "changes." for bulk update requests.
     * @return array<string, list<string>>
     */
    protected function metadataRules(string $prefix = ''): array
    {
        return [
            $prefix.'metadata' => [
                'nullable',
                'array',
                'max:50',
            ],
            $prefix.'metadata.*' => [
                'string',
                'max:500',
            ],
        ];
    }

    /**
     * @return array<string, string>|null
     */
    public function getMetadata(): ?array
    {
        assert($this->has('metadata'));
        $metadata = $this->input('metadata');

        return $metadata === null ? null : (array) $metadata;
    }

    /**
     * Validates that the task belongs to the project given in the input field $projectKey.
     * The check is skipped if the project ID is not a valid UUID, since the project ID rule already reports that error
     * and the query would otherwise fail in the database.
     */
    protected function taskBelongsToProjectRule(?Organization $organization, string $projectKey): ConditionalRules
    {
        if ($organization === null) {
            // The rules are also evaluated without a bound route (e.g. during API docs generation), so there is no organization yet
            return Rule::when(false, []);
        }

        $projectId = $this->input($projectKey);

        return Rule::when($projectId === null || Str::isUuid($projectId), [
            ExistsEloquent::make(Task::class, null, function (Builder $builder) use ($organization, $projectId): Builder {
                /** @var Builder<Task> $builder */
                return $builder->whereBelongsTo($organization, 'organization')
                    ->where('project_id', $projectId);
            })->uuid()->withMessage(__('validation.task_belongs_to_project')),
        ]);
    }
}
