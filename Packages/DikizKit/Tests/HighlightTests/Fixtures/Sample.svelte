<script>
  let items = ['a', 'b'];
  $: total = items.length;
</script>

{#if total > 0}
  <ul>
    {#each items as item}
      <li>{item}</li>
    {/each}
  </ul>
{/if}

<style>
  li { color: teal; }
</style>
