<?php

declare(strict_types=1);

namespace App\Extensions\Scramble;

use Dedoc\Scramble\GeneratorResult;
use Dedoc\Scramble\Support\Generator\OpenApi;
use Dedoc\Scramble\Support\ProNudge\ProNudgeCollector;
use Illuminate\Support\Collection;

/**
 * An OpenAPI document read back from the JSON cache (see JsonCachedGenerator).
 *
 * Only the document itself is cached. Diagnostics and nudges describe a generation run, so a
 * cached document has none.
 */
final class CachedDocumentResult extends GeneratorResult
{
    /**
     * @param  array<mixed, mixed>  $document
     */
    public function __construct(
        private readonly array $document,
    ) {
        parent::__construct(new OpenApi('3.1.0'), new Collection, new ProNudgeCollector);
    }

    /**
     * @return array<mixed, mixed>
     */
    public function spec(): array
    {
        return $this->document;
    }
}
